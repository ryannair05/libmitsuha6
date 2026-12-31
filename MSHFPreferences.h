#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Where Settings leaves a copy of the preferences for sandboxed apps, which can't see
/// the preference domain. The package knows the jailbreak's root when it is built.
FOUNDATION_EXPORT NSString *const MSHFSharedPreferencesPath;

NS_ASSUME_NONNULL_END
