set -x
sw_vers
A=/Applications/Folderer.app
mkdir -p $A/Contents/MacOS
cat > $A/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ingun.folderer</string><key>CFBundleExecutable</key><string>f</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleName</key><string>Folderer</string>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Folder</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.folder</string></array></dict></array>
</dict></plist>
P
swiftc diag/f.swift -o $A/Contents/MacOS/f && codesign -s - --force $A
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f $A
F=$A/Contents/MacOS/f
D=com.apple.LaunchServices/com.apple.launchservices.secure
opened() { rm -f /tmp/f.log; open /tmp/Box; sleep 4; echo "OPENED BY APP: $(cat /tmp/f.log 2>/dev/null)"; pkill -x f; sleep 1; }
mkdir -p /tmp/Box
$F who
P=~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist
defaults write $D LSHandlers -array-add '{LSHandlerContentType="public.folder";LSHandlerRoleAll="com.ingun.folderer";LSHandlerPreferredVersions={LSHandlerRoleAll="-";};}' '{LSHandlerContentType="public.directory";LSHandlerRoleAll="com.ingun.folderer";}' '{LSHandlerContentType="public.plain-text";LSHandlerRoleAll="com.apple.Safari";}'
sleep 2; ls -l $P; plutil -p $P
killall lsd; sudo killall lsd; sleep 5; $F who; $F text; opened
defaults write -g NSFileViewer com.ingun.folderer
$F who; opened
touch /tmp/Box/a.txt
rm -f /tmp/f.log; $F reveal /tmp/Box/a.txt; sleep 3; cat /tmp/f.log; pkill -x f
rm -f /tmp/f.log; $F reveal /tmp/Box; sleep 3; cat /tmp/f.log; pkill -x f
rm -f /tmp/f.log; open -R /tmp/Box/a.txt; sleep 3; cat /tmp/f.log; pkill -x f
rm -f /tmp/f.log; $F root /tmp/Box; sleep 3; cat /tmp/f.log; pkill -x f
echo end
