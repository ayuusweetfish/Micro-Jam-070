set -e

LOVE_FILE=${LOVE_FILE:-"/tmp/build.love"}
OUTPUT_ROOT=${OUTPUT_ROOT:-"/tmp/build_web"}

LOVEJS_ROOT=${LOVEJS_ROOT:-"$HOME/tools/love/node_modules/love.js"}
JS_RUN=${JS_RUN:-"deno run --allow-env --allow-read=${LOVEJS_ROOT} --allow-read=${LOVE_FILE} --allow-read=${OUTPUT_ROOT} --allow-write=${OUTPUT_ROOT} --allow-sys=umask --unstable-detect-cjs"}

TITLE="What a Circus!"
MEMORY=$((64 * 1048576))

CURDIR="$(dirname "$0")"

rm -rf "${OUTPUT_ROOT}"
${JS_RUN} "${LOVEJS_ROOT}/index.js" --title "${TITLE}" -c -m ${MEMORY} "${LOVE_FILE}" "${OUTPUT_ROOT}"
rm -rf "${OUTPUT_ROOT}/theme"
cp -p "${CURDIR}/index.html" "${OUTPUT_ROOT}/index.html"

# Replace package UUID
tmp_gamejs=$(mktemp)
sed 's|"package_uuid":"[^"]*"|"package_uuid":"b69ae95a-63f4-4441-9e83-829a1a593913"|' \
  "${OUTPUT_ROOT}/game.js" > "${tmp_gamejs}"
cat "${tmp_gamejs}" > "${OUTPUT_ROOT}/game.js"
rm -f "${tmp_gamejs}"

echo "Exported to ${OUTPUT_ROOT}"

(
  cd "${OUTPUT_ROOT}"
  find . -exec touch -t 198001010000 {} +
  ZIP_FILE="${OUTPUT_ROOT}/build_web.zip"
  find . -type f -print | sort | zip "${ZIP_FILE}" -X -@ -9
  sha1sum "${ZIP_FILE}"
)
