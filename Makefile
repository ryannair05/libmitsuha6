FINALPACKAGE = 1

THEOS_DEVICE_IP = 192.168.1.239

export TARGET = iphone:26.5:15.0
# Swift 5 emits arm64e Objective-C class metadata without class_ro_t pointer
# signing. Keep the Objective-C objects on the same ABI; mixing the two modes
# produces a dylib that iOS 15's Objective-C runtime cannot map safely.
export ADDITIONAL_CFLAGS = -DTHEOS_LEAN_AND_MEAN -DNS_BLOCK_ASSERTIONS=1 -fobjc-arc -O3 -fno-ptrauth-objc-class-ro

ARCHS = arm64 arm64e

THEOS_PACKAGE_SCHEME=rootless

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = libmitsuhaforever
$(LIBRARY_NAME)_OBJC_FILES = $(wildcard *.m)
$(LIBRARY_NAME)_FILES = $(wildcard *.swift)
$(LIBRARY_NAME)_SWIFT_BRIDGING_HEADER = libmitsuhaforever-Bridging-Header.h
$(LIBRARY_NAME)_FRAMEWORKS = ImageIO

ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
$(LIBRARY_NAME)_LDFLAGS += -install_name @rpath/libmitsuhaforever.dylib
endif

include $(THEOS_MAKE_PATH)/library.mk

after-install::
	install.exec "killall -9 SpringBoard"

stage::
	mkdir -p $(THEOS_STAGING_DIR)/usr/include/MitsuhaForever
	$(ECHO_NOTHING)rsync -a ./public/* $(THEOS_STAGING_DIR)/usr/include/MitsuhaForever $(FW_RSYNC_EXCLUDES)$(ECHO_END)
	mkdir -p $(THEOS)/include/MitsuhaForever
	cp -r ./public/* $(THEOS)/include/MitsuhaForever
ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
	cp $(THEOS_STAGING_DIR)/usr/lib/libmitsuhaforever.dylib $(THEOS_LIBRARY_PATH)/iphone/rootless/libmitsuhaforever.dylib
else
	cp $(THEOS_STAGING_DIR)/usr/lib/libmitsuhaforever.dylib $(THEOS_LIBRARY_PATH)/libmitsuhaforever.dylib
endif
