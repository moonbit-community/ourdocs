#!/bin/sh
set -eu

# The MoonHub Runner is non-root with a read-only system. Download verified
# Ubuntu packages into the job workspace and extract browser libraries locally.
. /etc/os-release
if [ "$ID" != ubuntu ]; then
  echo 'Browser CI dependencies require the Ubuntu runner.' >&2
  exit 1
fi
dependency_root="$PWD/.preview/editor-ci-deps"
mkdir -p "$dependency_root/lists/partial" "$dependency_root/archives/partial" "$dependency_root/root"
apt_get() {
  apt-get -o Dir::State::lists="$dependency_root/lists" \
    -o Dir::Cache::archives="$dependency_root/archives" \
    -o Debug::NoLocking=1 "$@"
}
apt_get -o APT::Update::Error-Mode=any update
apt_get install --download-only -y --no-install-recommends \
  libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 libcairo2 \
  libcups2t64 libdbus-1-3 libdrm2 libfontconfig1 libgbm1 libglib2.0-0t64 libnspr4 libnss3 \
  libpango-1.0-0 libx11-6 libxcb1 libxcomposite1 libxdamage1 libxext6 \
  libxfixes3 libxkbcommon0 libxrandr2 ffmpeg tini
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
# apt install --download-only can skip packages installed on the host.
# Download the test font packages and restrict Fontconfig to those directories.
test_font_directory() (
  package=$1
  relative_path="fonts/$package"
  mkdir -p "$dependency_root/$relative_path"
  cd "$dependency_root/$relative_path"
  apt_get download "$package" >&2
  for archive in ./*.deb; do
    dpkg-deb --extract "$archive" .
    rm -- "$archive"
  done
  printf '  <dir prefix="relative">%s/usr/share/fonts</dir>\n' "$relative_path"
)
{
  cat <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
EOF
  test_font_directory fonts-liberation
  test_font_directory fonts-noto-color-emoji
  test_font_directory fonts-wqy-zenhei
  cat <<'EOF'
  <cachedir prefix="relative">font-cache</cachedir>
</fontconfig>
EOF
} > "$dependency_root/fonts.conf"
printf '%s\n' 'Browser libraries prepared in the job workspace.'
