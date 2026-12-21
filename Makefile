VERSION := 1.5.0
APP := BasicTimer.app
BIN := $(APP)/Contents/MacOS/BasicTimer
PLIST := $(APP)/Contents/Info.plist
ICNS := Resources/AppIcon.icns
BUNDLE_ICNS := $(APP)/Contents/Resources/AppIcon.icns
DMG := dist/BasicTimer-$(VERSION)-universal.dmg

CFLAGS := -Os -flto -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0
TEST_CFLAGS := -Os -Wall -Wextra -Werror -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0
LDFLAGS := -Wl,-dead_strip -framework AppKit -framework CoreText -framework QuartzCore -framework ServiceManagement

.PHONY: all universal test icon dmg install run clean

all: $(BIN) $(PLIST) $(BUNDLE_ICNS)
	codesign --force --deep --sign - $(APP)

$(BIN): BasicTimer.m
	@mkdir -p $(APP)/Contents/MacOS
	clang $(CFLAGS) $(LDFLAGS) BasicTimer.m -o $(BIN)
	strip -x $(BIN)

universal: $(PLIST) $(BUNDLE_ICNS)
	@mkdir -p $(APP)/Contents/MacOS /tmp/bt-build
	clang $(CFLAGS) -arch arm64 $(LDFLAGS) BasicTimer.m -o /tmp/bt-build/BasicTimer-arm64
	clang $(CFLAGS) -arch x86_64 $(LDFLAGS) BasicTimer.m -o /tmp/bt-build/BasicTimer-x86_64
	lipo -create /tmp/bt-build/BasicTimer-arm64 /tmp/bt-build/BasicTimer-x86_64 -output $(BIN)
	strip -x $(BIN)
	rm -rf /tmp/bt-build
	codesign --force --deep --sign - $(APP)

test: BasicTimer.m tests/test_basictimer.m
	@mkdir -p /tmp/bt-build
	clang $(TEST_CFLAGS) $(LDFLAGS) tests/test_basictimer.m -o /tmp/bt-build/test_basictimer
	/tmp/bt-build/test_basictimer
	rm -rf /tmp/bt-build

$(ICNS): scripts/make_icon.m
	@mkdir -p Resources docs /tmp/BasicTimer.iconset
	clang -Os -fobjc-arc -framework AppKit -framework CoreGraphics scripts/make_icon.m -o /tmp/make_icon
	/tmp/make_icon /tmp/BasicTimer.iconset docs/icon.png
	iconutil -c icns /tmp/BasicTimer.iconset -o $(ICNS)
	rm -rf /tmp/BasicTimer.iconset /tmp/make_icon

icon: $(ICNS)

$(BUNDLE_ICNS): $(ICNS)
	@mkdir -p $(APP)/Contents/Resources
	cp $(ICNS) $(BUNDLE_ICNS)

$(PLIST): Info.plist
	@mkdir -p $(APP)/Contents
	cp Info.plist $(PLIST)

dmg: universal
	@mkdir -p dist
	rm -rf /tmp/bt-dmg-stage $(DMG)
	mkdir -p /tmp/bt-dmg-stage
	cp -R $(APP) /tmp/bt-dmg-stage/
	ln -s /Applications /tmp/bt-dmg-stage/Applications
	hdiutil create -volname "BasicTimer" -srcfolder /tmp/bt-dmg-stage -ov -format UDZO $(DMG)
	rm -rf /tmp/bt-dmg-stage
	@ls -lh $(DMG)

install: universal
	rm -rf /Applications/$(APP)
	cp -R $(APP) /Applications/$(APP)

run: all
	open $(APP)

clean:
	rm -rf $(APP) dist
