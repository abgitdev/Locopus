# Rewrite the packed INT4 draft in MLX's 4-bit layout, which oMLX reads. The codes stay as they are.
# A packed group of 256 weights becomes four MLX groups of 64: scale, and bias = offset * scale.
use strict;
use warnings;
use JSON::PP;

my ($source, $target) = @ARGV;
sub load_json {
  open my $fh, "<:raw", $_[0] or die "$_[0]: $!\n";
  local $/;
  return decode_json(scalar <$fh>);
}
open my $in, "<:raw", "$source/model.safetensors" or die "draft: $!\n";
sub take {
  my ($n) = @_;
  my $got = read($in, my $bytes, $n);
  die "draft: unexpected end\n" unless defined $got && $got == $n;
  return $bytes;
}
my $length = unpack "Q<", take(8);
my $tensors = decode_json(take($length));
delete $tensors->{__metadata__};
sub load {
  my ($from, $to) = @{$tensors->{$_[0]}{data_offsets}};
  seek($in, 8 + $length + $from, 0) or die "draft: $!\n";
  return take($to - $from);
}
# The value of every half-precision code.
my @half = map {
  my ($exponent, $fraction) = (($_ >> 10) & 31, $_ & 1023);
  my $value = $exponent ? 2 ** ($exponent - 15) * (1 + $fraction / 1024) : 2 ** -24 * $fraction;
  $_ & 0x8000 ? -$value : $value;
} 0 .. 65535;
# bfloat16 is the upper half of a float, rounded.
sub groups {
  my ($name, $bias) = @_;
  my $scale = load("$name.weight_scale");
  my $offset = $bias ? load("$name.weight_offset") : "";
  my ($out, $step) = ("", 1 << 17);
  for (my $at = 0; $at < length $scale; $at += $step) {
    my @value = map { $half[$_] } unpack "v*", substr($scale, $at, $step);
    if ($bias) {
      my $i = 0;
      $value[$i++] *= $half[$_] for unpack "v*", substr($offset, $at, $step);
    }
    $out .= pack "v*", map { ($_ + 0x8000 >> 16) x 4 } unpack "V*", pack "f<*", @value;
  }
  return $out;
}

my (%header, @writers);
my $end = 0;
sub add {
  my ($name, $type, $shape, $bytes, $writer) = @_;
  $header{$name} = {dtype => $type, shape => $shape, data_offsets => [$end, $end + $bytes]};
  $end += $bytes;
  push @writers, $writer;
}
my @names = sort keys %$tensors;
my @packed = map { /\A(.+)\.weight_packed\z/ ? $1 : () } @names;
die "draft: not a packed INT4 file\n" unless @packed;
# 32-bit words come first to stay aligned.
for my $name (@packed) {
  my ($rows, $width) = @{$tensors->{"$name.weight_packed"}{shape}};
  add("$name.weight", "U32", [$rows, $width / 4], $rows * $width, sub { load("$name.weight_packed") });
}
for my $name (@packed) {
  my ($rows, $groups) = @{$tensors->{"$name.weight_scale"}{shape}};
  my $shape = [$rows, 4 * $groups];
  add("$name.scales", "BF16", $shape, 8 * $rows * $groups, sub { groups($name, 0) });
  add("$name.biases", "BF16", $shape, 8 * $rows * $groups, sub { groups($name, 1) });
}
for my $name (grep { !/\.weight_(?:packed|scale|offset)\z/ } @names) {
  my $tensor = $tensors->{$name};
  add($name, $tensor->{dtype}, $tensor->{shape}, $tensor->{data_offsets}[1] - $tensor->{data_offsets}[0], sub { load($name) });
}

my $text = JSON::PP->new->canonical->encode({%header, __metadata__ => {format => "mlx"}});
$text .= " " x (-length($text) % 8);
open my $out, ">:raw", "$target/model.safetensors" or die "output: $!\n";
print {$out} pack("Q<", length $text), $text or die "output: $!\n";
for my $writer (@writers) { print {$out} $writer->() or die "output: $!\n" }
close $out or die "output: $!\n";

my $config = load_json("$source/config.json");
delete $config->{quantization_config};
$config->{quantization} = {group_size => 64, bits => 4};
open $out, ">:raw", "$target/config.json" or die "output: $!\n";
print {$out} encode_json($config) or die "output: $!\n";
close $out or die "output: $!\n";
