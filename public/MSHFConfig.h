#import "MSHFArtwork.h"
#import "MSHFBarView.h"
#import "MSHFDotView.h"
#import "MSHFJelloView.h"
#import "MSHFLineView.h"
#import "MSHFSiriView.h"

NS_ASSUME_NONNULL_BEGIN

/**
 Loads one renderer configuration from the MitsuhaSix preference domain.

 Create, reload, and use configurations on the main thread.
 */
@interface MSHFConfig : NSObject

/// Whether the selected application configuration is enabled.
@property (nonatomic, readonly) BOOL enabled;
/// Renderer identifier: 0 Jello, 1 Bar, 2 Line, 3 Dot, or 4 Siri.
@property (nonatomic, readonly) NSInteger style;
/// Color mode: 0 artwork, 1 RGB, or 2 fixed color.
@property (nonatomic, readonly) NSInteger colorMode;
/// Configured baseline Y coordinate, measured in view-local points.
@property (nonatomic, readonly) CGFloat waveOffset;
/// Additional baseline adjustment in points, applied on reload/configuration.
@property (nonatomic) CGFloat waveOffsetOffset;

/// The most recently created view. The configuration retains this view.
@property(nonatomic, strong, readonly, nullable) MSHFView *view;
/// The color of what is playing, for color mode 0. Until there is one, and in every
/// other mode, the waves have the configured color. Applies live, also to views that
/// are created later. See MSHFArtwork.h for getting it from a picture.
@property(nonatomic, strong, nullable) UIColor *artworkColor;

/**
 Builds a configuration from an already-loaded property-list dictionary.

 - Parameter dict: Trusted local property-list values.
 */
- (instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dict;

/**
 Loads the named MitsuhaSix application configuration.

 - Parameter name: Application suffix used by `MSHF<Application><Key>` keys.
 */
- (instancetype)initWithAppName:(NSString *)name;

/**
 Creates and retains the renderer selected by `style`.

 - Parameter frame: The view-local rendering rectangle, measured in points.
 - Returns: A configured renderer view.
 - Important: Call from the main thread. Style-specific geometry settings
   require creating a new view. Creating a replacement stops and releases the
   configuration's previous view; the host remains responsible for removing
   that old view and deactivating its constraints.
 */
- (MSHFView *)initializeViewWithFrame:(CGRect)frame;

/**
 Reloads preferences and applies supported live settings to the current view.

 Repeated calls are safe. Style changes require view recreation.

 - Important: Call from the main thread.
 */
- (void)reload;

@end

NS_ASSUME_NONNULL_END
