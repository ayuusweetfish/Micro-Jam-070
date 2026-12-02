set -e

LOVE_FILE=${LOVE_FILE:-"/tmp/build.love"}
OUTPUT_ROOT=${OUTPUT_ROOT:-"/tmp/build_web"}

LOVEJS_ROOT=${LOVEJS_ROOT:-"$HOME/tools/love/node_modules/love.js"}
JS_RUN=${JS_RUN:-"deno run --allow-env --allow-read=${LOVEJS_ROOT} --allow-read=${LOVE_FILE} --allow-read=${OUTPUT_ROOT} --allow-write=${OUTPUT_ROOT} --unstable-detect-cjs"}

TITLE="What a Circus!"
MEMORY=$((64 * 1048576))

rm -rf "${OUTPUT_ROOT}"
${JS_RUN} "${LOVEJS_ROOT}/index.js" --title "${TITLE}" -c -m ${MEMORY} "${LOVE_FILE}" "${OUTPUT_ROOT}"
rm -rf "${OUTPUT_ROOT}/theme"
cp -p misc/web/index.html "${OUTPUT_ROOT}/index.html"

echo "Exported to ${OUTPUT_ROOT}"
