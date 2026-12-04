set -e

LOVE_FILE=${LOVE_FILE:-"/tmp/build.love"}
OUTPUT_ROOT=${OUTPUT_ROOT:-"/tmp/build_web"}

TITLE="What a Circus!"
MEMORY=$((64 * 1048576))
UUID="b69ae95a-63f4-4441-9e83-829a1a593913"

CURDIR="$(dirname "$0")"

rm -rf "${OUTPUT_ROOT}"
mkdir -p "${OUTPUT_ROOT}"

cp "${LOVE_FILE}" "${OUTPUT_ROOT}/game.data"
cp "${CURDIR}/love.js" "${OUTPUT_ROOT}/love.js"
cp "${CURDIR}/love.wasm" "${OUTPUT_ROOT}/love.wasm"

metadata=$(printf '{"package_uuid":"%s","remote_package_size":%s,"files":[{"filename":"/game.love","crunched":0,"start":0,"end":%s,"audio":false}]}' \
  "${UUID}" "${SIZE}" "${SIZE}")
sed -e 's|{{{create_file_paths}}}||' \
    -e "s|{{{metadata}}}|${metadata}|" \
    "${CURDIR}/game.js" > "${OUTPUT_ROOT}/game.js"

sed -e "s|<title>.*</title>|<title>${TITLE}</title>|" \
    -e "s|INITIAL_MEMORY: [0-9]*|INITIAL_MEMORY: ${MEMORY}|" \
    "${CURDIR}/index.html" > "${OUTPUT_ROOT}/index.html"

echo "Exported to ${OUTPUT_ROOT}"

(
  cd "${OUTPUT_ROOT}"
  find . -exec touch -t 198001010000 {} +
  ZIP_FILE="${OUTPUT_ROOT}/build_web.zip"
  find . -type f -print | sort | zip "${ZIP_FILE}" -X -@ -9
  sha1sum "${ZIP_FILE}"
)
