set -e

MEGASOURCE=${1:-$PWD}
J=${J:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || getconf NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || nproc || echo 1)}
echo MEGASOURCE=${MEGASOURCE}
echo J=${J}

# git clone https://github.com/Davidobot/megasource -b emscripten --depth 1 --recursive
# git clone https://github.com/Davidobot/love.git --revision 32e0716b43a51686f5fa9ac04ca08b6410b698a5 --depth 1 megasource/libs/love

git -C "${MEGASOURCE}/libs/love" checkout 32e0716b43a51686f5fa9ac04ca08b6410b698a5 .
git -C "${MEGASOURCE}/libs/love" apply "$PWD/megasource_love.diff"

(
  cd ${MEGASOURCE}

  mkdir -p build/release build/compat

  false && (
    cd build/release
    emcmake cmake ${MEGASOURCE} -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DLOVE_JIT=0 -DCMAKE_BUILD_TYPE=Release
    emmake make -j${J}
    # love/love.js love/love.wasm love/love.worker.js
  )

  (
    cd build/compat
    emcmake cmake ${MEGASOURCE} -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DLOVE_JIT=0 -DCMAKE_BUILD_TYPE=Release -DLOVEJS_COMPAT=1 -DSEXPORT_ALL=1 -DSMAIN_MODULE=1 -DSERROR_ON_UNDEFINED_SYMBOLS=0
    emmake make -j${J}
    # love/love.js love/love.wasm
  )
)

# Patch love.js:
# git clone https://github.com/Davidobot/love.js.git --revision c4f04e185033a7c9fbefa9be3bec88c41a90421b --depth 1
# git -C love.js apply "$PWD/love.js.diff"
# (cd love.js && npm i)
# mv megasource/build/compat/love/love.{js,wasm} love.js/src/compat/
