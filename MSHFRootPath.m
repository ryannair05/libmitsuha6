#import "MSHFRootPath.h"

#ifdef THEOS_PACKAGE_INSTALL_PREFIX
#import <rootless.h>
#endif

NSString * _Nonnull MSHFMitsuhaPreferencesPath(void) {
#ifdef THEOS_PACKAGE_INSTALL_PREFIX
    NSString *path = ROOT_PATH_NS(
        @"/var/mobile/Library/Preferences/com.ryannair05.mitsuhasix.plist");
    return path ?: @"/var/jb/var/mobile/Library/Preferences/com.ryannair05.mitsuhasix.plist";
#else
    return @"/var/mobile/Library/Preferences/com.ryannair05.mitsuhasix.plist";
#endif
}
