#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class MSHFView;

/// Process-wide owner of the subscription, its transport and frame delivery.
/// Call every method on the main thread.
@interface MSHFAudioHub : NSObject

/// Returns the one audio hub in the current UI process.
+ (instancetype)sharedHub;

/// Registers a weakly held view and reports whether fixed capacity was available.
- (BOOL)registerView:(MSHFView *)view;
/// Removes a view and unsubscribes when no active views remain.
- (void)unregisterView:(MSHFView *)view;
/// Reconciles zeroed weak slots after a view is deallocated.
- (void)pruneDeallocatedViews;
/// Recomputes rate, feature mask, and grace after configuration changes.
- (void)viewConfigurationDidChange;

@end

NS_ASSUME_NONNULL_END
