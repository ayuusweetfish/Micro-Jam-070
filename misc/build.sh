set -e

OUTPUT_ROOT=${OUTPUT_ROOT:-"/tmp/love_build"}

TITLE="What a Circus!"
MEMORY=$((64 * 1048576))
UUID="b69ae95a-63f4-4441-9e83-829a1a593913"

# ------------ Preparation ------------ #

CURDIR="$(cd "$(dirname "$0")" && pwd)"

rm -rf "${OUTPUT_ROOT}"
mkdir -p "${OUTPUT_ROOT}"

LOVE_FILE="${OUTPUT_ROOT}/game.love"
WEB_OUTPUT_ROOT="${OUTPUT_ROOT}/web"

# ------------ LOVE package ------------ #

t=$(mktemp -d)
(cd "${CURDIR}/.." && cp -pr aud img main.lua src "$t/")
(
  cd "$t/" || exit
  if [ "$1" != "nomin" ]; then
    echo Minifying
    find . -type f -name '*.lua' | while read i; do
      qjs --std "${CURDIR}/build/luamin.mjs" -c < "$i" > "$t/_tmp"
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

# ------------ Web ------------ #

mkdir -p "${WEB_OUTPUT_ROOT}"

cp "${LOVE_FILE}" "${WEB_OUTPUT_ROOT}/game.data"
cp "${CURDIR}/build/love.js" "${WEB_OUTPUT_ROOT}/love.js"
cp "${CURDIR}/build/love.wasm" "${WEB_OUTPUT_ROOT}/love.wasm"

SIZE=$(wc -c "${LOVE_FILE}" | awk '{ print $1 }')

metadata=$(printf '{"package_uuid":"%s","remote_package_size":%s,"files":[{"filename":"/game.love","crunched":0,"start":0,"end":%s,"audio":false}]}' \
  "${UUID}" "${SIZE}" "${SIZE}")
sed \
  -e 's|{{{create_file_paths}}}||' \
  -e "s|{{{metadata}}}|${metadata}|" \
  "${CURDIR}/build/game.js" > "${WEB_OUTPUT_ROOT}/game.js"

sed \
  -e "s|<title>.*</title>|<title>${TITLE}</title>|" \
  -e "s|INITIAL_MEMORY: [0-9]*|INITIAL_MEMORY: ${MEMORY}|" \
  "${CURDIR}/build/index.html" > "${WEB_OUTPUT_ROOT}/index.html"

(
  cd "${WEB_OUTPUT_ROOT}"
  find . -exec touch -t 198001010000 {} +
  ZIP_FILE="${OUTPUT_ROOT}/web.zip"
  find . -type f -print | sort | zip "${ZIP_FILE}" -X -@ -9
  sha1sum "${ZIP_FILE}"
)
