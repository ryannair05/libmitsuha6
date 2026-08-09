#import "MSHFAudioHub.h"

#import "MSHFProtocol.h"
#import "MSHFViewInternal.h"

#import <QuartzCore/QuartzCore.h>
#import <arpa/inet.h>
#import <errno.h>
#import <fcntl.h>
#import <mach/mach_time.h>
#import <math.h>
#import <netinet/in.h>
#import <os/lock.h>
#import <stdlib.h>
#import <sys/socket.h>
#import <unistd.h>

static dispatch_queue_t MSHFHubQueue;
static dispatch_source_t MSHFHubReadSource;
static dispatch_source_t MSHFHubSubscriptionTimer;
static dispatch_source_t MSHFHubStalenessTimer;
static int MSHFHubSocket = -1;
static uint64_t MSHFHubSocketGeneration = 0;
static uint64_t MSHFHubClientSessionID = 0;
static uint64_t MSHFHubServerInstanceID = 0;
static uint64_t MSHFHubRequestSequence = 0;
static uint64_t MSHFHubLastFeatureSequence = 0;
static uint64_t MSHFHubLastFeatureNanoseconds = 0;
static uint32_t MSHFHubFeatureMask = 0;
static uint16_t MSHFHubFeatureRate = 24;
static uint16_t MSHFHubGraceSeconds = 0;
static BOOL MSHFHubSubscriptionActive = NO;
static BOOL MSHFHubOutputStale = NO;
static BOOL MSHFHubServerResetPending = NO;
static struct sockaddr_in MSHFHubServerAddress;
static mach_timebase_info_data_t MSHFHubTimebase;
static os_unfair_lock MSHFHubLatestFrameLock = OS_UNFAIR_LOCK_INIT;
static MSHFFeatureFrame MSHFHubLatestFrame;
static uint64_t MSHFHubLatestGeneration = 0;
static uint64_t MSHFHubDeliveryEpoch = 0;
static BOOL MSHFHubMainDeliveryPending = NO;

static const NSUInteger MSHFHubViewCapacity = 32;
static const NSUInteger MSHFHubMaximumPacketsPerRead = 64;
static const uint64_t MSHFHubFeatureStaleNanoseconds =
    1500 * NSEC_PER_MSEC;
static __weak MSHFView *MSHFHubViews[32];
static CADisplayLink *MSHFHubDisplayLink;
static uint64_t MSHFHubMainDeliveryEpoch = 0;

typedef struct {
    MSHFFeatureFrame frame;
    uint64_t frameGeneration;
    uint64_t deliveryEpoch;
} MSHFHubFrameSnapshot;

static BOOL MSHFHubContainsView(MSHFView *view) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (MSHFHubViews[index] == view) {
            return YES;
        }
    }
    return NO;
}

static BOOL MSHFHubHasViews(void) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (MSHFHubViews[index] != nil) {
            return YES;
        }
    }
    return NO;
}

static uint64_t MSHFHubMonotonicNanoseconds(void) {
    uint64_t ticks = mach_continuous_time();
    __uint128_t scaled = (__uint128_t)ticks * MSHFHubTimebase.numer;
    return (uint64_t)(scaled / MSHFHubTimebase.denom);
}

static BOOL MSHFHubAddressIsServer(const struct sockaddr_in *address) {
    return address && address->sin_family == AF_INET &&
           address->sin_addr.s_addr == htonl(INADDR_LOOPBACK) &&
           address->sin_port == htons(MSHF_PROTOCOL_PORT);
}

static void MSHFHubResetFeatureSequence(void) {
    MSHFHubLastFeatureSequence = 0;
}

static void MSHFHubCopyLatestFrame(MSHFHubFrameSnapshot *snapshot) {
    if (!snapshot) {
        return;
    }
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    snapshot->frame = MSHFHubLatestFrame;
    snapshot->frameGeneration = MSHFHubLatestGeneration;
    snapshot->deliveryEpoch = MSHFHubDeliveryEpoch;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
}

static uint64_t MSHFHubCurrentFrameGeneration(void) {
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    uint64_t generation = MSHFHubLatestGeneration;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
    return generation;
}

static void MSHFHubResetViews(void) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = MSHFHubViews[index];
        [view mshf_resetAudioState];
    }
}

static void MSHFHubCloseSocket(void) {
    dispatch_source_t source = MSHFHubReadSource;
    MSHFHubReadSource = nil;
    MSHFHubSocket = -1;
    MSHFHubResetFeatureSequence();
    if (source) {
        dispatch_source_cancel(source);
    }
}

static BOOL MSHFHubOpenSocket(void) {
    if (MSHFHubSocket >= 0) {
        return YES;
    }

    int descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (descriptor < 0) {
        return NO;
    }
    int flags = fcntl(descriptor, F_GETFL, 0);
    if (flags < 0 || fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) < 0) {
        close(descriptor);
        return NO;
    }

    struct sockaddr_in localAddress = {0};
    localAddress.sin_family = AF_INET;
    localAddress.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    localAddress.sin_port = 0;
    if (bind(descriptor, (const struct sockaddr *)&localAddress,
             sizeof(localAddress)) < 0) {
        close(descriptor);
        return NO;
    }

    dispatch_source_t readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, descriptor, 0, MSHFHubQueue);

    uint64_t generation = ++MSHFHubSocketGeneration;
    MSHFHubSocket = descriptor;
    MSHFHubReadSource = readSource;
    dispatch_source_set_event_handler(readSource, ^{
      extern void MSHFHubReadPackets(void);
      MSHFHubReadPackets();
    });
    dispatch_source_set_cancel_handler(readSource, ^{
      close(descriptor);
      if (MSHFHubSocketGeneration == generation &&
          MSHFHubSocket == descriptor) {
          MSHFHubSocket = -1;
      }
    });
    dispatch_activate(readSource);
    return YES;
}

static BOOL MSHFHubSendPacket(uint16_t type, const uint8_t *payload,
                              uint16_t payloadLength) {
    if (MSHFHubSocket < 0 ||
        payloadLength >
            MSHF_PROTOCOL_MAX_PACKET_SIZE - MSHF_PROTOCOL_HEADER_SIZE) {
        return NO;
    }
    uint8_t packet[MSHF_PROTOCOL_MAX_PACKET_SIZE];
    MSHFEncodeHeader(packet, type, payloadLength, MSHFHubClientSessionID,
MSHFHubServerInstanceID, ++MSHFHubRequestSequence);
    if (payloadLength) {
        memcpy(packet + MSHF_PROTOCOL_HEADER_SIZE, payload, payloadLength);
    }
    ssize_t sent = sendto(MSHFHubSocket, packet,
                          MSHF_PROTOCOL_HEADER_SIZE + payloadLength, 0,
                          (const struct sockaddr *)&MSHFHubServerAddress,
                          sizeof(MSHFHubServerAddress));
    BOOL success =
        sent == (ssize_t)(MSHF_PROTOCOL_HEADER_SIZE + payloadLength);
    if (!success) {
        MSHFHubCloseSocket();
    }
    return success;
}

static void MSHFHubSendSubscribe(void) {
    if (!MSHFHubSubscriptionActive || !MSHFHubOpenSocket()) {
        return;
    }
    uint8_t payload[MSHF_PROTOCOL_SUBSCRIBE_PAYLOAD_SIZE] = {0};
    uint8_t *cursor = payload;
    MSHFWriteU32(cursor, MSHFHubFeatureMask);
    cursor += sizeof(uint32_t);
    MSHFWriteU16(cursor, MSHFHubFeatureRate);
    cursor += sizeof(uint16_t);
    MSHFWriteU16(cursor, MSHFHubGraceSeconds);
    MSHFHubSendPacket(MSHFMessageTypeSubscribe, payload, sizeof(payload));
}

static void MSHFHubBeginSubscription(void) {
    if (!MSHFHubSubscriptionActive) {
        return;
    }
    if (MSHFHubClientSessionID == 0) {
        arc4random_buf(&MSHFHubClientSessionID,
                      sizeof(MSHFHubClientSessionID));
        if (MSHFHubClientSessionID == 0) {
            MSHFHubClientSessionID = 1;
        }
    }
    MSHFHubLastFeatureNanoseconds = MSHFHubMonotonicNanoseconds();
    MSHFHubOutputStale = NO;
    MSHFHubSendSubscribe();
}

/**
 Coalesces feature packets into at most one outstanding main-queue delivery.

 Threading: Called only on `MSHFHubQueue`. The main block takes a bounded lock
 long enough to copy the newest complete frame, then applies that copy to
 weakly registered views after unlocking. A generation change schedules
 exactly one follow-up so the newest frame cannot become stranded.
 */
static void MSHFHubScheduleMainDelivery(void) {
    if (MSHFHubMainDeliveryPending) {
        return;
    }
    MSHFHubMainDeliveryPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      // Snapshot when main actually begins the delivery. This makes a busy
      // main queue consume the newest frame instead of replaying the frame
      // that originally scheduled this block.
      MSHFHubFrameSnapshot snapshot = {0};
      MSHFHubCopyLatestFrame(&snapshot);
      if (MSHFHubMainDeliveryEpoch != snapshot.deliveryEpoch) {
          MSHFHubMainDeliveryEpoch = snapshot.deliveryEpoch;
          MSHFHubResetViews();
      }
      for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
          MSHFView *view = MSHFHubViews[index];
          if (view.isMSHFRunning) {
              [view mshf_applyFeatureFrame:&snapshot.frame];
          }
      }
      MSHFHubDisplayLink.paused = NO;

      uint64_t deliveredGeneration = snapshot.frameGeneration;
      dispatch_async(MSHFHubQueue, ^{
        MSHFHubMainDeliveryPending = NO;
        if (MSHFHubCurrentFrameGeneration() != deliveredGeneration) {
            MSHFHubScheduleMainDelivery();
        }
      });
    });
}

static void MSHFHubPublishFrame(const MSHFFeatureFrame *frame) {
    BOOL advancesDeliveryEpoch = MSHFHubServerResetPending;
    MSHFHubServerResetPending = NO;
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    if (advancesDeliveryEpoch) {
        ++MSHFHubDeliveryEpoch;
    }
    MSHFHubLatestFrame = *frame;
    ++MSHFHubLatestGeneration;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
    MSHFHubScheduleMainDelivery();
}

static BOOL MSHFHubDecodeFeature(const uint8_t *payload, uint16_t length,
                                 uint64_t sequence,
                                 MSHFFeatureFrame *frame) {
    if (!payload || !frame || length < MSHF_PROTOCOL_FEATURE_PREFIX_SIZE) {
        return NO;
    }
    memset(frame, 0, sizeof(*frame));
    frame->sequence = sequence;
    const uint8_t *cursor = payload;
    frame->streamEpoch = MSHFReadU64(cursor);
    cursor += sizeof(uint64_t);
    frame->presentFeatureMask = MSHFReadU32(cursor);
    cursor += sizeof(uint32_t);
    frame->status = MSHFReadU32(cursor);
    cursor += sizeof(uint32_t);
    frame->sampleRate = MSHFReadF32(cursor);
    cursor += sizeof(float);
    frame->rms = MSHFReadF32(cursor);
    cursor += sizeof(float);
    frame->peak = MSHFReadF32(cursor);
    cursor += sizeof(float);

    if (frame->sequence == 0 || frame->streamEpoch == 0 ||
        frame->sequence <= MSHFHubLastFeatureSequence ||
        frame->presentFeatureMask == 0 ||
        (frame->presentFeatureMask & ~MSHFFeatureMaskAll) != 0 ||
        !isfinite(frame->sampleRate) || frame->sampleRate <= 0 ||
        !isfinite(frame->rms) || !isfinite(frame->peak)) {
        return NO;
    }
    uint16_t expectedLength =
        MSHFFeaturePayloadLength(frame->presentFeatureMask);
    if (expectedLength == 0 || length != expectedLength) {
        return NO;
    }

    if (frame->presentFeatureMask & MSHFFeatureMaskWaveform) {
        for (uint16_t index = 0;
             index < MSHF_PROTOCOL_MAX_FEATURE_VALUES; ++index) {
            float value = MSHFReadF32(cursor);
            if (!isfinite(value) || value < -1.001f || value > 1.001f) {
                return NO;
            }
            frame->waveform[index] = value;
            cursor += sizeof(float);
        }
    }
    if (frame->presentFeatureMask & MSHFFeatureMaskSpectrum) {
        for (uint16_t index = 0;
             index < MSHF_PROTOCOL_MAX_FEATURE_VALUES; ++index) {
            float value = MSHFReadF32(cursor);
            if (!isfinite(value) || value < -0.001f || value > 1.001f) {
                return NO;
            }
            frame->spectrum[index] = value;
            cursor += sizeof(float);
        }
    }
    return cursor == payload + length;
}

static void MSHFHubHandlePacket(const uint8_t *packet, size_t length,
                                const struct sockaddr_in *address) {
    if (!MSHFHubAddressIsServer(address)) {
        return;
    }
    MSHFPacketHeader header = {0};
    if (!MSHFDecodeHeader(packet, length, &header) ||
        header.clientSessionID != MSHFHubClientSessionID ||
        header.serverInstanceID == 0) {
        return;
    }

    if (MSHFHubServerInstanceID != 0 &&
        MSHFHubServerInstanceID != header.serverInstanceID) {
        MSHFHubResetFeatureSequence();
        MSHFHubServerResetPending = YES;
    }
    MSHFHubServerInstanceID = header.serverInstanceID;

    const uint8_t *payload = packet + MSHF_PROTOCOL_HEADER_SIZE;
    if (header.type != MSHFMessageTypeFeature) {
        return;
    }

    MSHFFeatureFrame frame;
    if (MSHFHubDecodeFeature(payload, header.payloadLength, header.sequence,
                             &frame)) {
        MSHFHubLastFeatureSequence = frame.sequence;
        MSHFHubLastFeatureNanoseconds = MSHFHubMonotonicNanoseconds();
        MSHFHubOutputStale = NO;
        MSHFHubPublishFrame(&frame);
    }
}

void MSHFHubReadPackets(void) {
    for (NSUInteger count = 0; count < MSHFHubMaximumPacketsPerRead; ++count) {
        uint8_t packet[MSHF_PROTOCOL_MAX_PACKET_SIZE];
        struct sockaddr_in address = {0};
        socklen_t addressLength = sizeof(address);
        ssize_t received = recvfrom(MSHFHubSocket, packet, sizeof(packet), 0,
                                    (struct sockaddr *)&address,
                                    &addressLength);
        if (received < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                break;
            }
            MSHFHubCloseSocket();
            break;
        }
        if (received > 0 && addressLength == sizeof(address)) {
            MSHFHubHandlePacket(packet, (size_t)received, &address);
        }
    }
}

@interface MSHFAudioHub ()
- (void)mshf_displayLinkDidFire:(CADisplayLink *)displayLink;
@end

@implementation MSHFAudioHub

+ (instancetype)sharedHub {
    static MSHFAudioHub *hub;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      hub = [[self alloc] init];
    });
    return hub;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        mach_timebase_info(&MSHFHubTimebase);
        MSHFHubQueue = dispatch_queue_create(
            "com.ryannair05.libmitsuha6.audiohub", DISPATCH_QUEUE_SERIAL);

        memset(&MSHFHubServerAddress, 0, sizeof(MSHFHubServerAddress));
        MSHFHubServerAddress.sin_family = AF_INET;
        MSHFHubServerAddress.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        MSHFHubServerAddress.sin_port = htons(MSHF_PROTOCOL_PORT);

        MSHFHubSubscriptionTimer = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0, MSHFHubQueue);
        dispatch_source_set_event_handler(MSHFHubSubscriptionTimer, ^{
          if (!MSHFHubSubscriptionActive) {
              return;
          }
          MSHFHubSendSubscribe();
        });
        dispatch_source_set_timer(MSHFHubSubscriptionTimer,
                                  DISPATCH_TIME_FOREVER,
                                  DISPATCH_TIME_FOREVER, 0);
        dispatch_activate(MSHFHubSubscriptionTimer);

        MSHFHubStalenessTimer = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0, MSHFHubQueue);
        dispatch_source_set_event_handler(MSHFHubStalenessTimer, ^{
          if (!MSHFHubSubscriptionActive || MSHFHubOutputStale ||
              !MSHFHubLastFeatureNanoseconds) {
              return;
          }
          uint64_t now = MSHFHubMonotonicNanoseconds();
          if (now - MSHFHubLastFeatureNanoseconds <=
              MSHFHubFeatureStaleNanoseconds) {
              return;
          }
          MSHFHubOutputStale = YES;
          uint64_t staleGeneration = MSHFHubCurrentFrameGeneration();
          dispatch_async(dispatch_get_main_queue(), ^{
            if (MSHFHubCurrentFrameGeneration() == staleGeneration) {
                MSHFHubResetViews();
            }
          });
        });
        dispatch_source_set_timer(MSHFHubStalenessTimer,
                                  DISPATCH_TIME_FOREVER,
                                  DISPATCH_TIME_FOREVER, 0);
        dispatch_activate(MSHFHubStalenessTimer);
    }
    return self;
}

- (void)mshf_ensureDisplayLink {
    NSAssert([NSThread isMainThread], @"Display link must be main-thread owned");
    if (MSHFHubDisplayLink) {
        return;
    }
    MSHFHubDisplayLink =
        [CADisplayLink displayLinkWithTarget:self
                                    selector:@selector(mshf_displayLinkDidFire:)];
    [MSHFHubDisplayLink addToRunLoop:NSRunLoop.mainRunLoop
                             forMode:NSRunLoopCommonModes];
    MSHFHubDisplayLink.paused = YES;
}

- (void)mshf_updateConfiguration {
    NSAssert([NSThread isMainThread], @"View configuration must be read on main");
    uint32_t mask = 0;
    NSInteger rate = 5;
    BOOL warm = NO;
    NSUInteger count = 0;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = MSHFHubViews[index];
        if (!view.isMSHFRunning) {
            continue;
        }
        ++count;
        mask |= view.audioFeatureMode == MSHFAudioFeatureModeSpectrum
                    ? MSHFFeatureMaskSpectrum
                    : MSHFFeatureMaskWaveform;
        rate = MAX(rate, view.preferredFramesPerSecond);
        warm = warm || view.keepsAudioCaptureWarm;
    }
    rate = MIN(MAX(rate, 5), 60);

    [self mshf_ensureDisplayLink];
    MSHFHubDisplayLink.preferredFrameRateRange =
        CAFrameRateRangeMake(MAX(5, rate / 2), rate, rate);
    if (count == 0) {
        MSHFHubDisplayLink.paused = YES;
    }

    dispatch_async(MSHFHubQueue, ^{
      BOOL wasActive = MSHFHubSubscriptionActive;
      MSHFHubFeatureMask = mask;
      MSHFHubFeatureRate = (uint16_t)rate;
      MSHFHubGraceSeconds = warm ? 10 : 0;
      MSHFHubSubscriptionActive = count > 0;

      if (!MSHFHubSubscriptionActive) {
          if (wasActive && MSHFHubSocket >= 0) {
              MSHFHubSendPacket(MSHFMessageTypeUnsubscribe, NULL, 0);
          }
          dispatch_source_set_timer(MSHFHubSubscriptionTimer,
                                    DISPATCH_TIME_FOREVER,
                                    DISPATCH_TIME_FOREVER, 0);
          dispatch_source_set_timer(MSHFHubStalenessTimer,
                                    DISPATCH_TIME_FOREVER,
                                    DISPATCH_TIME_FOREVER, 0);
          MSHFHubCloseSocket();
      } else {
          dispatch_source_set_timer(
              MSHFHubSubscriptionTimer,
              dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
              5 * NSEC_PER_SEC,
              100 * NSEC_PER_MSEC);
          dispatch_source_set_timer(
              MSHFHubStalenessTimer,
              dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
              500 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
          if (!wasActive) {
              MSHFHubBeginSubscription();
          } else {
              MSHFHubSendSubscribe();
          }
      }
    });
}

- (void)registerView:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self registerView:view];
        });
        return;
    }
    if (!MSHFHubContainsView(view)) {
        for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
            if (MSHFHubViews[index] == nil) {
                MSHFHubViews[index] = view;
                break;
            }
        }
    }
    [self mshf_updateConfiguration];
}

- (void)unregisterView:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self unregisterView:view];
        });
        return;
    }
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (MSHFHubViews[index] == view) {
            MSHFHubViews[index] = nil;
        }
    }
    [self mshf_updateConfiguration];
}

- (void)pruneDeallocatedViews {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self pruneDeallocatedViews];
        });
        return;
    }
    // Zeroing-weak slots are already nil after the view finishes deallocating.
    [self mshf_updateConfiguration];
}

- (void)viewConfigurationDidChange:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self viewConfigurationDidChange:view];
        });
        return;
    }
    if (MSHFHubContainsView(view)) {
        [self mshf_updateConfiguration];
    }
}

- (void)setViewsNeedDisplay {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self setViewsNeedDisplay];
        });
        return;
    }
    if (MSHFHubHasViews()) {
        [self mshf_ensureDisplayLink];
        MSHFHubDisplayLink.paused = NO;
    }
}

- (void)mshf_displayLinkDidFire:(CADisplayLink *)displayLink {
    BOOL remainsDirty = NO;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = MSHFHubViews[index];
        if (view.isMSHFRunning) {
            remainsDirty |=
                [view mshf_renderIfNeededAtTimestamp:displayLink.timestamp];
        }
    }
    if (!remainsDirty) {
        displayLink.paused = YES;
    }
}

@end
