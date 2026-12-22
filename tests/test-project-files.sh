#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
grep -qxF 'MIT License' LICENSE
grep -qxF 'Copyright (c) 2026 abgitdev' LICENSE
grep -qF 'Permission is hereby granted, free of charge' LICENSE
grep -qF 'THE SOFTWARE IS PROVIDED "AS IS"' LICENSE
if [ "$#" -gt 0 ]; then
    cmp LICENSE "$1/Contents/Resources/LICENSE"
fi
echo 'OK: MIT license and copyright'
grep -qF 'https://github.com/abgitdev/Locopus/security/advisories/new' SECURITY.md
test -s THIRD_PARTY_NOTICES.md
test ! -e THIRD_PARTY.md
for component in Splash llama.cpp 'Claude Code' Homebrew Qwen4-35B-A3B DFlash2; do
    grep -qF "$component" THIRD_PARTY_NOTICES.md
done
if [ "$#" -gt 0 ]; then
    cmp THIRD_PARTY_NOTICES.md "$1/Contents/Resources/THIRD_PARTY_NOTICES.md"
    test ! -e "$1/Contents/Resources/THIRD_PARTY.md"
fi
echo 'OK: private security contact and packaged third-party notices'
test ! -e README.en.md
result=0
LC_ALL=C /usr/bin/grep -nI -E $'[\xd0-\xd3][\x80-\xbf]' README.md CHANGELOG.md docs/DECISIONS.md THIRD_PARTY_NOTICES.md || result=$?
test "$result" -eq 1
echo 'OK: one English README and English public documents'
if grep -q '^QWEN4_CACHE_DIR=' lib/common.sh; then
    echo 'FAIL: unused runtime cache setting is present' >&2
    exit 1
fi
grep -qF '## Interface languages' app/native/README.md
result=0
LC_ALL=C /usr/bin/grep -rIn -E $'[\xd0-\xd3][\x80-\xbf]' bin lib app/build-apps.sh || result=$?
test "$result" -eq 1
echo 'OK: shell translations live in localized resources'

# The preview renderer can include metadata that does not belong in public artwork.
/usr/bin/perl -0777 -ne '
    die "Invalid PNG: $ARGV\n" unless substr($_, 0, 8) eq "\x89PNG\r\n\x1a\n";
    my $i = 8;
    while ($i + 12 <= length) {
        my ($size, $type) = unpack "Na4", substr($_, $i, 8);
        die "Remove $type metadata from $ARGV\n" if $type =~ /^(eXIf|caBX|tEXt|iTXt|zTXt)$/;
        $i += $size + 12;
        last if $type eq "IEND";
    }
    die "Truncated PNG: $ARGV\n" unless $i == length && substr($_, -8, 4) eq "IEND";
' docs/images/*.png app/resources/*.png
echo 'OK: public PNG files have no EXIF, content credentials or text metadata'
