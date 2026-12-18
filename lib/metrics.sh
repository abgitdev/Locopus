# Numeric data only. Match overlapping Splash requests by id and llama.cpp by slot.
locopus_metrics() {
  [ -r "$QWEN4_SERVER_LOG" ] || return 0
  { [ ! -r "$QWEN4_SERVER_LOG.1" ] || tail -c 524288 "$QWEN4_SERVER_LOG.1"; tail -c 524288 "$QWEN4_SERVER_LOG"; } 2>/dev/null |
    tail -c 524288 | LC_ALL=C /usr/bin/perl -MJSON::PP -e '
    use strict;
    my ($start, $legacy) = @ARGV;
    my (%timing, %prompt, @rows, %acceleration);
    my $num = qr/[0-9]+(?:\.[0-9]+)?/;
    sub record {
      my ($r) = @_;
      return unless $r->{decode} > 0 && $r->{decode} < 1000000;
      push @rows, $r;
      shift @rows if @rows > 5;
    }
    # Only parse numeric fields from engine diagnostics. The startup lines can
    # fall outside the 512 KiB tail while the server is still running.
    my %memory;
    sub memory_line {
      if (/omlx\.process_memory_enforcer .*Metal cap \(($num)GB,/) {
        $memory{metalCapGB}=$1+0;
      } elsif (/omlx\.engine_pool .*PLE forced to SSD .*resident ($num)GB .*under the ($num)GB memory ceiling \(mmap needs ($num)GB\)/) {
        @memory{qw(residentGB ceilingGB mappedGB)}=($1+0,$2+0,$3+0);
        $memory{forced}=JSON::PP::true;
      } elsif (/omlx\.patches\..*PLE mode for .*: (mmap|resident)\s*$/) {
        $memory{mode}=$1;
        delete @memory{qw(residentGB ceilingGB mappedGB forced)} if $1 eq "resident";
      } elsif (/omlx\.engine_pool .*Loaded model: .*?\(actual: ($num)GB,/) {
        $memory{loadedGB}=$1+0;
      }
    }
    my ($log,$marker)=@ARGV[2,3];
    if (-f $marker && !-l $marker && open(my $index,"<",$marker)) {
      if (my ($inode,$pos) = (scalar(<$index>) // "") =~ /\A(\d+) (\d+)\s*\z/) {
        for my $file ($log,"$log.1") {
          next unless -f $file && !-l $file && open(my $fh,"<",$file);
          next unless (stat $fh)[1] == $inode && seek($fh,$pos,0);
          my $header;
          read($fh,$header,65536);
          for (split /\n/,$header) {
            last if index($_,$start)==0 || index($_,$legacy)==0;
            memory_line();
          }
          last;
        }
      }
    }
    sub phase {
      my ($name)=@_;
      $acceleration{omlxPhase}=$name;
      $acceleration{omlxActive}=($name eq "active" || $name eq "batch") ? JSON::PP::true : JSON::PP::false;
    }
    while (<STDIN>) {
      s/\e\[[0-9;]*m//g;
      if (index($_, $start) == 0 || index($_, $legacy) == 0) {
        %timing=(); %prompt=(); @rows=(); %acceleration=(); %memory=(); next;
      }
      memory_line() if /omlx\./;
      if (/omlx\.patches\..*MTP/) {
        if (/MTP path activated for uid=\d+/ || /Lightning MTP batch activated/) {
          phase(/batch activated/ ? "batch" : "active");
          delete @acceleration{qw(mtpAccepted mtpGenerated)};
        } elsif (/MTP\[\d+\] re-entry probe started/) {
          phase("probe");
        } elsif (/MTP\[\d+\] re-entry probe succeeded/) {
          phase("active");
        } elsif (/MTP\[\d+\] parked for |Lightning MTP batch parked:/) {
          phase("paused");
        } elsif (/MTP\[\d+\] finish=([\w-]+)/) {
          my $reason=$1;
          phase($reason =~ /parked/ ? "paused" : $reason =~ /handoff/ ? "handoff" :
            $reason =~ /fallback/ ? "fallback" : "finished");
        } elsif (/MTP .*fallback to standard|MTP dispatch patch failed/) {
          phase("fallback");
        }
        if (/MTP\[\d+\].*?accept=(\d+)\/(\d+)/ && $1 <= $2) {
          @acceleration{qw(mtpAccepted mtpGenerated)}=($1+0,$2+0);
        }
      }
      # Each completion line is self-contained. Concurrent requests can finish
      # out of order. Do not associate nearby scheduler/cache lines by time.
      if (/omlx\.server .*Anthropic message: .*?, (\d+) tokens in ($num)s \(($num) tok\/s\)/) {
        # The last segment may end in ordinary decode. Do not leave the UI
        # paused after the request completes.
        phase("finished") if ($acceleration{omlxPhase} // "") eq "paused";
        my $row={source=>"oMLX",output=>$1+0,decode=>$3+0};
        # The logged duration includes prefill. The rate covers generation only.
        $row->{elapsedSeconds}=$2+0 if $2>0 && $2<86400;
        $row->{clock}=$1 if /^\d{4}-\d\d-\d\d (\d\d:\d\d:\d\d)/;
        record($row);
        next;
      }
      if (/\bstatistics\s+draft[-_]mtp:.*?#gen tokens\s*=\s*(\d+).*?#acc tokens\s*=\s*(\d+)/i) {
        if ($1>0 && $2<=$1) { @acceleration{qw(mtpGenerated mtpAccepted)}=($1+0,$2+0) }
      }
      if (/(?:unknown|unrecognized|invalid) (?:option|argument|value).*?(?:--spec-type|draft-mtp)/i) {
        $acceleration{mtpFailure}="flag";
      } elsif (/failed to (?:create|initializ[e]?) .*?MTP context|MTP context .*? failed|failed to load draft model/i) {
        $acceleration{mtpFailure}="head";
      }
      if (/draft acceptance(?: rate)?\s*=\s*[\d.]+\s*\(\s*(\d+) accepted\s*\/\s*(\d+) generated/) {
        @acceleration{qw(draftAccepted draftGenerated)}=($1+0,$2+0) if $2>0 && $1<=$2;
      }
      if (/TTFT of request (\d+): ($num) ms: own prefill ($num)/) {
        $timing{$1}=[$2+0,$3+0]; next;
      }
      if (/Done .*?request (\d+) .*?input ([0-9,]+) .*?cached ([0-9,]+) .*?output ([0-9,]+) .*?TTFT ($num)(ms|s).*? ($num) tok\/s/) {
        my ($id,$in,$cache,$out,$ttft,$unit,$rate)=($1,$2,$3,$4,$5,$6,$7);
        s/,//g for ($in,$cache,$out);
        my $t=delete $timing{$id};
        my $row={source=>"Splash",request=>$id+0,input=>$in+0,cached=>$cache+0,output=>$out+0,
          ttft=>($t ? $t->[0] : $ttft*($unit eq "ms" ? 1 : 1000)),decode=>$rate+0};
        $row->{clock}=$1 if /^(\d\d:\d\d:\d\d)/;
        # Do not count cached input as work, or approximate prefill with TTFT.
        my $fresh=$in-$cache;
        $row->{prefill}=int(10000*$fresh/$t->[1]+0.5)/10 if $t && $t->[1]>0 && $fresh>0 && !/deduplicated/;
        delete $acceleration{cycleTokens};
        if (/($num) tok\/cycle/) { $row->{cycleTokens} = $acceleration{cycleTokens} = $1+0 }
        record($row);
        next;
      }
      my $slot = /(?:slot|id)\s*[:=]?\s*(\d+)/ ? $1 : "default";
      if (/(prompt\s+)?eval time\s*=\s*$num\s*ms\s*\/\s*(\d+)\s*tokens?.*?($num)\s+tokens per second/) {
        my ($isInput,$count,$rate)=($1,$2+0,$3+0);
        if ($isInput) { $prompt{$slot}={prefill=>$rate,input=>$count}; next }
        my $r=delete($prompt{$slot}) || {};
        record({%$r,source=>"llama.cpp",decode=>$rate,output=>$count});
      }
    }
    my $speed = @rows ? $rows[-1]->{decode} : undef;
    $acceleration{omlxMemory}=\%memory if %memory;
    print encode_json({%acceleration,speed=>$speed, samples=>[reverse @rows]});
  ' "$QWEN4_SERVER_LOG_START" "$QWEN4_SERVER_LOG_LEGACY" "$QWEN4_SERVER_LOG" "${QWEN4_HOME:-}/server.omlx-log"
}
