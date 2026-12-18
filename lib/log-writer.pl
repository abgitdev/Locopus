use strict;
use warnings;
use Errno qw(ENOENT);
use Fcntl qw(:DEFAULT :flock :mode);
use File::Basename qw(dirname);
use File::Temp qw(tempfile);

# A launch and its background engine share the same bound and one older generation.
my ($path) = @ARGV;
my $limit = 20 * 1024 * 1024;
my $older = "$path.1";
umask 0077;

sub private_file {
    my ($file, $flags) = @_;
    sysopen(my $handle, $file, $flags | O_NOFOLLOW | O_NONBLOCK, 0600)
        or die "Cannot open log: $!\n";
    my @info = stat $handle;
    @info && S_ISREG($info[2]) && $info[3] == 1 && $info[4] == $<
        or die "Invalid log file\n";
    chmod 0600, $handle or die "Cannot protect log: $!\n";
    return ($handle, $info[7]);
}

sub check_generation {
    my ($file) = @_;
    my @info = lstat $file;
    return if !@info && $! == ENOENT;
    @info && S_ISREG($info[2]) && $info[3] == 1 && $info[4] == $<
        or die "Invalid log generation\n";
    return $info[7];
}

sub keep_tail {
    my ($input, $size) = @_;
    my ($copy, $temporary) = tempfile('.log-XXXXXX', DIR => dirname($path), UNLINK => 1);
    seek $input, $size - $limit, 0 or die "Cannot read old log: $!\n";
    for (my $left = $limit; $left > 0;) {
        my $count = read $input, my $bytes, $left > 65536 ? 65536 : $left;
        defined $count && $count > 0 or die "Cannot read old log: $!\n";
        print {$copy} $bytes or die "Cannot keep old log: $!\n";
        $left -= $count;
    }
    close $copy or die "Cannot close old log: $!\n";
    rename $temporary, $older or die "Cannot rotate log: $!\n";
}

my ($lock) = private_file("$path.lock", O_WRONLY | O_CREAT);
while (1) {
    my $read = sysread STDIN, my $block, 65536;
    defined $read or die "Cannot read log output: $!\n";
    last if $read == 0;
    flock $lock, LOCK_EX or die "Cannot lock log: $!\n";
    my $older_size = check_generation($older);
    my ($out, $size) = private_file($path, O_RDWR | O_APPEND | O_CREAT);
    if ($size + $read > $limit) {
        if ($size > $limit) {
            keep_tail($out, $size);
            close $out or die "Cannot close log: $!\n";
            unlink $path or die "Cannot reset oversized log: $!\n";
        } else {
            close $out or die "Cannot close log: $!\n";
            rename $path, $older or die "Cannot rotate log: $!\n";
        }
        ($out) = private_file($path, O_WRONLY | O_APPEND | O_CREAT);
    } elsif (defined $older_size && $older_size > $limit) {
        my ($previous, $size) = private_file($older, O_RDONLY);
        keep_tail($previous, $size) if $size > $limit;
        close $previous or die "Cannot close old log: $!\n";
    }
    print {$out} $block or die "Cannot write log: $!\n";
    close $out or die "Cannot close log: $!\n";
    flock $lock, LOCK_UN or die "Cannot unlock log: $!\n";
}
