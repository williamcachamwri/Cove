#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-Release}
case "$mode" in
  Release) flags=(-O2) ;;
  Debug)   flags=(-O0) ;;
  ASan)    flags=(-O1 -fsanitize=address -fno-omit-frame-pointer) ;;
  TSan)    flags=(-O1 -fsanitize=thread -fno-omit-frame-pointer) ;;
  *) echo "Usage: $0 [Release|Debug|ASan|TSan] [test]" >&2; exit 1 ;;
esac

out="build/$mode"
app="$out/DockClone.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/obj"

common_flags=(-mmacosx-version-min=26.0 -arch arm64 -g "-fdebug-prefix-map=$PWD=." "-ffile-prefix-map=$PWD=." -Wall -Wextra -Werror -ISources "${flags[@]}")
c_flags=(-std=c11 "${common_flags[@]}")
objc_flags=(-fobjc-arc "${common_flags[@]}")
link_flags=(-framework AppKit -framework CoreGraphics -framework QuartzCore -framework CoreText -framework CoreServices -framework ApplicationServices -framework Metal -framework Carbon -lm)

objects=()

# Compile pure C modules
for src in Sources/*.c; do
  obj="$out/obj/$(basename "$src" .c).o"
  xcrun clang "${c_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")
done

# Compile pure Objective-C modules (zero Swift!)
for src in Sources/*.m; do
  obj="$out/obj/$(basename "$src" .m).o"
  xcrun clang "${objc_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")

echo "[$MODE] Bootstrap build driver initialized"
