#import <Foundation/Foundation.h>
#import "MSHFProtocol.h"

NS_ASSUME_NONNULL_BEGIN

@class MSHFView;

typedef struct {
    uint64_t sequence;
    uint64_t streamEpoch;
    uint32_t presentFeatureMask;
    uint32_t status;
    float sampleRate;
    float rms;
    float peak;
    float waveform[MSHF_PROTOCOL_MAX_FEATURE_VALUES];
    float spectrum[MSHF_PROTOCOL_MAX_FEATURE_VALUES];
} MSHFFeatureFrame;

/// Process-wide owner of the loopback socket, subscription, and display link.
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
- (void)viewConfigurationDidChange:(MSHFView *)view;
/// Wakes the shared display link for dirty-only rendering.
- (void)setViewsNeedDisplay;

@end

NS_ASSUME_NONNULL_END
