:<<BATCH
  start .\misc\love\love-11.5-win64\love.exe .
  exit /b
BATCH

wd=$(dirname "$0")

if [ "$(uname -s | tr '[:upper:]' '[:lower:]')" = "darwin" ]; then
  "$wd/misc/love/love-11.5.app/Contents/MacOS/love" "$wd"
else
  love "$wd"
fi
