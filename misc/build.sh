set -e

LOVE_FILE=${LOVE_FILE:-"/tmp/build.love"}

LUAMIN_ROOT=${LUAMIN_ROOT:-"$HOME/tools/love/node_modules/luamin"}
JS_RUN=${JS_RUN:-"deno run"}

cd "$(dirname "$0")/.."

t=$(mktemp -d)
wd=$PWD
cp -pr aud img main.lua src "$t/"
(
  cd "$t/" || exit
  if [ "$1" != "nomin" ]; then
    echo Minifying
    find . -type f -name '*.lua' | while read i; do
      ${JS_RUN} "${LUAMIN_ROOT}/bin/luamin" -c < "$i" > "$t/_tmp"
      mv "$t/_tmp" "$i"
    done
  fi
  find . -exec touch -t 198001010000 {} +
  rm -f "${LOVE_FILE}"
  mkdir -p "$(dirname "${LOVE_FILE}")"
  find . -type f -print | sort | zip "${LOVE_FILE}" -X -@ -9
  sha1sum "${LOVE_FILE}"
)

rm -rf "$t"
