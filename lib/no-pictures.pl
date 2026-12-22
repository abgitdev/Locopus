# A Claude Code hook for a model that runs as text only. The engine answers a picture with an error,
# and the picture stays in the chat, so every later message would fail too. Usage: no-pictures.pl REASON
use strict;
use warnings;
use JSON::PP;

my $reason = $ARGV[0];
utf8::decode($reason);
local $/;
my $call = eval { decode_json(scalar <STDIN>) } or exit 0;
my $event = $call->{hook_event_name} // "";
if ($event eq "UserPromptSubmit" && ($call->{prompt} // "") =~ /\[Image #\d+\]/) {
  print encode_json({decision => "block", reason => $reason});
} elsif ($event eq "PreToolUse" && ($call->{tool_input}{file_path} // "") =~ /\.(?:png|jpe?g|gif|webp)\z/i) {
  print encode_json({hookSpecificOutput => {hookEventName => $event, permissionDecision => "deny",
    permissionDecisionReason => $reason}});
}
