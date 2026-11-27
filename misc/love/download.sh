F=$(mktemp)

wget -O "$F" https://github.com/love2d/love/releases/download/11.5/love-11.5-macos.zip
unzip "$F"
mv love.app love-11.5.app

wget -O "$F" https://github.com/love2d/love/releases/download/11.5/love-11.5-win64.zip
unzip "$F"

rm -f "$F"
