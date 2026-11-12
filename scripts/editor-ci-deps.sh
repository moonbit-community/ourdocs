#!/bin/sh
set -eu

# The MoonHub Runner is non-root with a read-only system. Download verified
# Debian packages into the job workspace and extract browser libraries locally.
. /etc/os-release
if [ "$ID" != debian ] || [ "$VERSION_ID" != 12 ]; then
  echo 'Browser CI dependencies require Debian 12.' >&2
  exit 1
fi
dependency_root="$PWD/.preview/editor-ci-deps"
mkdir -p "$dependency_root/lists/partial" "$dependency_root/archives/partial" "$dependency_root/root"
apt-get -o Dir::State::lists="$dependency_root/lists" \
  -o Dir::Cache::archives="$dependency_root/archives" \
  -o Debug::NoLocking=1 update
apt-get -o Dir::State::lists="$dependency_root/lists" \
  -o Dir::Cache::archives="$dependency_root/archives" \
  -o Debug::NoLocking=1 install --download-only -y --no-install-recommends \
  libasound2 libatk-bridge2.0-0 libatk1.0-0 libatspi2.0-0 libcairo2 \
  libcups2 libdbus-1-3 libdrm2 libgbm1 libglib2.0-0 libnspr4 libnss3 \
  libpango-1.0-0 libx11-6 libxcb1 libxcomposite1 libxdamage1 libxext6 \
  libxfixes3 libxkbcommon0 libxrandr2 fonts-liberation fonts-noto-color-emoji \
  fonts-wqy-zenhei ffmpeg tini
for package in "$dependency_root"/archives/*.deb; do
  [ -f "$package" ] || continue
  dpkg-deb --extract "$package" "$dependency_root/root"
done
# Some decoder dependencies live in private subdirectories (for example PulseAudio
# and BLAS). Record the complete extracted library tree instead of one arch dir.
find "$dependency_root/root" -type f -name '*.so*' -printf '%h\n' | sort -u | paste -sd: - > "$dependency_root/library-path"
image_libraries=$(cat "$dependency_root/library-path")
for decoder in ffmpeg ffprobe; do
  env -i LD_LIBRARY_PATH="$image_libraries" "$dependency_root/root/usr/bin/$decoder" -version > /dev/null
done
cat > "$dependency_root/fonts.conf" <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
  <dir prefix="relative">root/usr/share/fonts</dir>
  <cachedir prefix="relative">font-cache</cachedir>
</fontconfig>
EOF
printf '%s\n' 'Browser libraries prepared in the job workspace.'
