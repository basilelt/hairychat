#!/usr/bin/env bash
set -euo pipefail

bundle="$1"
arch="$2"
out="$3"

case "$arch" in
  x64) tool_arch=x86_64; tool_sha=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0 ;;
  arm64) tool_arch=aarch64; tool_sha=f0837e7448a0c1e4e650a93bb3e85802546e60654ef287576f46c71c126a9158 ;;
  *) echo "unsupported arch $arch"; exit 1 ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
tool="$work/appimagetool"
curl -fsSL -o "$tool" "https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-$tool_arch.AppImage"
echo "$tool_sha  $tool" | sha256sum -c -
chmod +x "$tool"

appdir="$work/HairyChat.AppDir"
mkdir -p "$appdir/usr/bin" "$appdir/usr/share/applications" "$appdir/usr/share/icons/hicolor/512x512/apps"
cp -a "$bundle"/. "$appdir/usr/bin/"
cp "$root/linux/packaging/hairychat.desktop" "$appdir/io.github.basilelt.hairychat.desktop"
cp "$root/linux/packaging/hairychat.desktop" "$appdir/usr/share/applications/"
icon="$appdir/usr/share/icons/hicolor/512x512/apps/io.github.basilelt.hairychat.png"
if command -v convert >/dev/null; then
  convert "$root/assets/logo/img/logo.png" -resize 512x512 "$icon"
else
  cp "$root/assets/logo/img/logo.png" "$icon"
fi
mkdir -p "$appdir/usr/bin/lib"
system_libs='^(libc|libm|libdl|librt|libpthread|libresolv|libutil|libgcc_s|libstdc\+\+|libglib-2\.0|libgobject-2\.0|libgio-2\.0|libgmodule-2\.0|libgthread-2\.0|libgtk-3|libgdk-3|libgdk_pixbuf-2\.0|libpango.*|libcairo.*|libatk.*|libharfbuzz.*|libfontconfig|libfreetype|libfribidi|libpixman-1|libepoxy|libasound|libpulse.*|libdbus-1|libudev|libsystemd|libdrm.*|libvulkan|libGL.*|libEGL|libOpenGL|libgbm|libwayland.*|libxcb.*|libX11(-xcb)?|libXext|libXrender|libXcursor|libXfixes|libXi|libXrandr|libXinerama|libXcomposite|libXdamage|libXau|libXdmcp)\.so'
for lib in $(ldconfig -p | awk '/libmpv\.so\.[0-9]+ / {print $NF}' | sort -u); do
  cp -L "$lib" "$appdir/usr/bin/lib/"
  ldd "$lib" | awk '/=> \// {print $3}' | while read -r dep; do
    if ! basename "$dep" | grep -Eq "$system_libs"; then cp -Ln "$dep" "$appdir/usr/bin/lib/"; fi
  done
done
cp "$icon" "$appdir/io.github.basilelt.hairychat.png"
cat >"$appdir/AppRun" <<'RUN'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$here/usr/bin/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$here/usr/bin/fluffychat" "$@"
RUN
chmod +x "$appdir/AppRun"

ARCH="$tool_arch" "$tool" --appimage-extract-and-run "$appdir" "$out"
ls -l "$out"
