#!/bin/bash
# Пересобирает APT-репозиторий: Packages (+ bz2/gz) и Release
set -e
cd "$(dirname "$0")"

rm -f Packages Packages.bz2 Packages.gz Release

for deb in packages/*.deb; do
    [ -e "$deb" ] || continue

    # Один блок control, но с принудительно правильным Filename/Size/хэшами
    dpkg-deb -f "$deb" > /tmp/_ctl.txt

    size=$(stat -c%s "$deb")
    md5=$(md5sum "$deb" | cut -d' ' -f1)
    sha1=$(sha1sum "$deb" | cut -d' ' -f1)
    sha256=$(sha256sum "$deb" | cut -d' ' -f1)

    grep -v -i '^\(Filename\|Size\|MD5sum\|MD5Sum\|SHA1\|SHA256\|Installed-Size\):' /tmp/_ctl.txt >> Packages
    {
        echo "Installed-Size: $(dpkg-deb -f "$deb" Installed-Size 2>/dev/null || echo 0)"
        echo "Filename: $deb"
        echo "Size: $size"
        echo "MD5sum: $md5"
        echo "SHA1: $sha1"
        echo "SHA256: $sha256"
        echo
    } >> Packages
done

bzip2 -kf Packages
gzip -kf -9 Packages

DATE=$(date -u '+%a, %d %b %Y %H:%M:%S UTC')

{
    echo "Origin: PillDotsFix"
    echo "Label: PillDotsFix"
    echo "Suite: stable"
    echo "Version: 1.0"
    echo "Codename: ios"
    echo "Date: $DATE"
    echo "Architectures: iphoneos-arm64 iphoneos-arm"
    echo "Components: main"
    echo "Description: PillDotsFix Repo"
    echo "MD5Sum:"
    for f in Packages Packages.bz2 Packages.gz; do
        printf " %s %16s %s\n" "$(md5sum "$f" | cut -d' ' -f1)" "$(stat -c%s "$f")" "$f"
    done
    echo "SHA256:"
    for f in Packages Packages.bz2 Packages.gz; do
        printf " %s %16s %s\n" "$(sha256sum "$f" | cut -d' ' -f1)" "$(stat -c%s "$f")" "$f"
    done
} > Release

echo "--- packages ---"
grep -E '^(Package|Version|Architecture|Filename|Size):' Packages