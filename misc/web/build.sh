LOVEJS_ROOT=${LOVEJS_ROOT:-/mnt/data/artf/lovejs/love.js}
JS_RUN=${JS_RUN:-"deno run --allow-env --allow-read=\"${LOVEJS_ROOT}\" --allow-read=\"${LOVE_FILE}\" --allow-read=\"${OUTPUT_ROOT}\" --allow-write=\"${OUTPUT_ROOT}\" --unstable-detect-cjs"}

TITLE="What a Circus!"
LOVE_FILE=${LOVE_FILE:-"/tmp/build.love"}
OUTPUT_ROOT=${OUTPUT_ROOT:-"/tmp/build_web"}
MEMORY=$((64 * 1048576))

rm -rf "${OUTPUT_ROOT}"
${JS_RUN} "${LOVEJS_ROOT}/index.js" --title "${TITLE}" -c -m ${MEMORY} "${LOVE_FILE}" "${OUTPUT_ROOT}"
rm -rf "${OUTPUT_ROOT}/theme"
cp -p misc/web/index.html "${OUTPUT_ROOT}/index.html"
