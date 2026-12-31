#import "MSHFAudioHub.h"

#import "MSHFProtocol.h"
#import "MSHFViewInternal.h"

#import <arpa/inet.h>
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <netinet/in.h>
#import <os/lock.h>
#import <QuartzCore/QuartzCore.h>
#import <stdlib.h>
#import <sys/socket.h>
#import <time.h>
#import <unistd.h>

enum { MSHFHubViewCapacity = 32 };
static const uint64_t MSHFHubFeatureStaleNanoseconds =
    MSHF_PROTOCOL_SILENCE_INTERVAL_NS * 3 / 2;
static const uint32_t MSHFHubSubscribeEveryTicks = 5;
/// More shapes than this a second only cost work: the waves can't follow them.
static const float MSHFHubMaximumFeatureRate = 30;

/**
 Transport and session state, confined to `queue` once the hub exists.

 With a server in this process, `queue` targets the server's queue. The server
 then calls `MSHFHubPublishFrame` directly, already serialized with everything
 here, without a socket, a lease or a second thread.
 */
static struct {
    dispatch_queue_t queue;
    const MSHFLocalServer *localServer;
    dispatch_source_t readSource;
    dispatch_source_t timer;
    int socketDescriptor;
    uint32_t timerTicks;
    uint64_t clientSessionID;
    uint64_t serverInstanceID;
    uint64_t requestSequence;
    uint64_t lastFeatureSequence;
    uint64_t lastFeatureNanoseconds;
    uint32_t featureMask;
    uint16_t featureRate;
    uint16_t graceSeconds;
    uint32_t sentFeatureMask;
    uint16_t sentFeatureRate;
    uint16_t sentGraceSeconds;
    BOOL subscriptionActive;
    BOOL outputStale;
} Transport = {.socketDescriptor = -1, .featureRate = 30};

/**
 The only state shared between queues: the newest complete frame. A frame that
 arrives before the display asks for one replaces the last.
 */
static struct {
    os_unfair_lock lock;
    /// Whether the display link runs. It rests while the waves do.
    BOOL drawing;
    BOOL valid;
    uint64_t generation;
    /// When the frame's audio arrived, on the clock of `CACurrentMediaTime`.
    uint64_t nanoseconds;
    MSHFFeatureFrame frame;
} Latest = {.lock = OS_UNFAIR_LOCK_INIT};

@interface MSHFAudioHub () {
  @public
    // Main-thread-owned registry and configuration state.
    __weak MSHFView *_views[MSHFHubViewCapacity];
    NSUInteger _viewHighWater;
    BOOL _configurationUpdatePending;
    /// The one clock that moves the waves. Audio only says where to.
    CADisplayLink *_displayLink;
    uint64_t _drawnGeneration;
}
- (void)mshf_audioDidStop;
@end

static MSHFAudioHub *MSHFHub;

/// The clock of `CACurrentMediaTime`.
static uint64_t MSHFHubNanoseconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

#pragma mark - The latest frame

static void MSHFHubStartDrawing(void) {
    os_unfair_lock_lock(&Latest.lock);
    Latest.drawing = YES;
    os_unfair_lock_unlock(&Latest.lock);
    MSHFHub->_displayLink.paused = NO;
}

static void MSHFHubPublishFrame(const MSHFFeatureFrame *frame) {
    os_unfair_lock_lock(&Latest.lock);
    Latest.frame = *frame;
    Latest.valid = YES;
    Latest.nanoseconds = MSHFHubNanoseconds();
    ++Latest.generation;
    const BOOL wake = !Latest.drawing;
    Latest.drawing = YES;
    os_unfair_lock_unlock(&Latest.lock);
    if (wake) {
        dispatch_async(dispatch_get_main_queue(), ^{
          MSHFHub->_displayLink.paused = NO;
        });
    }
}

/** Invalidates the latest frame between subscription lifetimes. */
static void MSHFHubInvalidateFrame(void) {
    os_unfair_lock_lock(&Latest.lock);
    Latest.valid = NO;
    ++Latest.generation;
    os_unfair_lock_unlock(&Latest.lock);
}

static uint64_t MSHFHubLatestGeneration(void) {
    os_unfair_lock_lock(&Latest.lock);
    const uint64_t generation = Latest.generation;
    os_unfair_lock_unlock(&Latest.lock);
    return generation;
}

#pragma mark - Packets from the server

/// Reads a payload, unless its length doesn't fit what it says is in it. The server
/// has already limited every value to its range.
static BOOL MSHFHubDecodeFeature(const uint8_t *payload, uint16_t length,
                                 MSHFFeatureFrame *frame) {
    if (length < MSHF_PROTOCOL_FEATURE_PREFIX_SIZE ||
        length != MSHFFeaturePayloadLength(
                      MSHFReadU32(payload + sizeof(frame->streamEpoch)))) {
        return NO;
    }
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
    if (frame->presentFeatureMask & MSHFFeatureMaskWaveform) {
        MSHFReadF32Array(cursor, frame->waveform,
                         MSHF_PROTOCOL_MAX_FEATURE_VALUES);
        cursor += sizeof(frame->waveform);
    }
    if (frame->presentFeatureMask & MSHFFeatureMaskSpectrum) {
        MSHFReadF32Array(cursor, frame->spectrum,
                         MSHF_PROTOCOL_MAX_FEATURE_VALUES);
    }
    return YES;
}

/// Leaves `frame` alone if the packet isn't a newer frame for this client.
static BOOL MSHFHubDecodePacket(const uint8_t *packet, size_t length,
                                MSHFFeatureFrame *frame) {
    MSHFPacketHeader header = {0};
    if (!MSHFDecodeHeader(packet, length, &header) ||
        header.type != MSHFMessageTypeFeature ||
        header.clientSessionID != Transport.clientSessionID ||
        // A server that restarted counts from the beginning again.
        (header.serverInstanceID == Transport.serverInstanceID &&
         header.sequence <= Transport.lastFeatureSequence) ||
        !MSHFHubDecodeFeature(packet + MSHF_PROTOCOL_HEADER_SIZE,
                              header.payloadLength, frame)) {
        return NO;
    }
    Transport.serverInstanceID = header.serverInstanceID;
    Transport.lastFeatureSequence = header.sequence;
    return YES;
}

#pragma mark - Socket

static void MSHFHubCloseSocket(void) {
    Transport.socketDescriptor = -1;
    Transport.lastFeatureSequence = 0;
    if (Transport.readSource) {
        // The cancel handler closes the descriptor.
        dispatch_source_cancel(Transport.readSource);
        Transport.readSource = nil;
    }
}

/// Drains queued datagrams in a bounded burst and publishes only the newest frame.
static void MSHFHubReadSocket(void) {
    static const NSUInteger kMaximumBatch = 16;
    MSHFFeatureFrame newest;
    BOOL hasNewest = NO;
    for (NSUInteger count = 0; count < kMaximumBatch; ++count) {
        uint8_t packet[MSHF_PROTOCOL_MAX_PACKET_SIZE];
        const ssize_t received =
            recv(Transport.socketDescriptor, packet, sizeof(packet), 0);
        if (received >= 0) {
            hasNewest |= MSHFHubDecodePacket(packet, (size_t)received, &newest);
        } else if (errno != EINTR) {
            if (errno != EAGAIN) {
                // Nobody listens at the port. The next lease tries again.
                MSHFHubCloseSocket();
            }
            break;
        }
    }
    if (hasNewest) {
        Transport.lastFeatureNanoseconds = MSHFHubNanoseconds();
        Transport.outputStale = NO;
        MSHFHubPublishFrame(&newest);
    }
}

/// Opens a socket that is connected to the server, so that the kernel drops what
/// anyone else sends to it.
static BOOL MSHFHubOpenSocket(void) {
    if (Transport.socketDescriptor >= 0) {
        return YES;
    }
    const int descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (descriptor < 0) {
        return NO;
    }
    const struct sockaddr_in server = {
        .sin_family = AF_INET,
        .sin_addr.s_addr = htonl(INADDR_LOOPBACK),
        .sin_port = htons(MSHF_PROTOCOL_PORT),
    };
    if (fcntl(descriptor, F_SETFL, O_NONBLOCK) < 0 ||
        connect(descriptor, (const struct sockaddr *)&server, sizeof(server)) < 0) {
        close(descriptor);
        return NO;
    }
    dispatch_source_t readSource =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)descriptor, 0,
                               Transport.queue);
    dispatch_source_set_event_handler(readSource, ^{
      MSHFHubReadSocket();
    });
    dispatch_source_set_cancel_handler(readSource, ^{
      close(descriptor);
    });
    Transport.socketDescriptor = descriptor;
    Transport.readSource = readSource;
    dispatch_activate(readSource);
    return YES;
}

#pragma mark - Requests to the server

static void MSHFHubSend(uint16_t type, const uint8_t *payload,
                        uint16_t payloadLength) {
    uint8_t packet[MSHF_PROTOCOL_HEADER_SIZE +
                   MSHF_PROTOCOL_SUBSCRIBE_PAYLOAD_SIZE];
    const size_t length = MSHF_PROTOCOL_HEADER_SIZE + payloadLength;
    MSHFEncodeHeader(packet, type, payloadLength, Transport.clientSessionID, 0,
                     ++Transport.requestSequence);
    if (payloadLength) {
        memcpy(packet + MSHF_PROTOCOL_HEADER_SIZE, payload, payloadLength);
    }
    if (MSHFHubOpenSocket() &&
        send(Transport.socketDescriptor, packet, length, 0) < 0) {
        MSHFHubCloseSocket();
    }
}

static void MSHFHubSubscribe(void) {
    Transport.sentFeatureMask = Transport.featureMask;
    Transport.sentFeatureRate = Transport.featureRate;
    Transport.sentGraceSeconds = Transport.graceSeconds;
    if (Transport.localServer) {
        Transport.localServer->subscribe(
            Transport.clientSessionID, Transport.featureMask,
            Transport.featureRate, Transport.graceSeconds, MSHFHubPublishFrame);
        return;
    }
    uint8_t payload[MSHF_PROTOCOL_SUBSCRIBE_PAYLOAD_SIZE];
    MSHFWriteU32(payload, Transport.featureMask);
    MSHFWriteU16(payload + 4, Transport.featureRate);
    MSHFWriteU16(payload + 6, Transport.graceSeconds);
    MSHFHubSend(MSHFMessageTypeSubscribe, payload, sizeof(payload));
}

/** Once a second: renews the lease, and notices when frames stop coming. */
static void MSHFHubTimerFired(void) {
    if (++Transport.timerTicks % MSHFHubSubscribeEveryTicks == 0) {
        MSHFHubSubscribe();
    }
    if (Transport.outputStale ||
        MSHFHubNanoseconds() - Transport.lastFeatureNanoseconds <=
            MSHFHubFeatureStaleNanoseconds) {
        return;
    }
    Transport.outputStale = YES;
    const uint64_t staleGeneration = MSHFHubLatestGeneration();
    dispatch_async(dispatch_get_main_queue(), ^{
      if (MSHFHubLatestGeneration() == staleGeneration) {
          [MSHFHub mshf_audioDidStop];
      }
    });
}

static void MSHFHubStartTimer(void) {
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                                     0, 0, Transport.queue);
    dispatch_source_set_event_handler(timer, ^{
      MSHFHubTimerFired();
    });
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                              NSEC_PER_SEC, 250 * NSEC_PER_MSEC);
    dispatch_activate(timer);
    Transport.timer = timer;
    Transport.timerTicks = 0;
}

static void MSHFHubSetSubscriptionActive(BOOL active) {
    if (active == Transport.subscriptionActive) {
        if (active &&
            (Transport.featureMask != Transport.sentFeatureMask ||
             Transport.featureRate != Transport.sentFeatureRate ||
             Transport.graceSeconds != Transport.sentGraceSeconds)) {
            MSHFHubSubscribe();
        }
        return;
    }
    Transport.subscriptionActive = active;
    MSHFHubInvalidateFrame();
    if (active) {
        Transport.lastFeatureNanoseconds = MSHFHubNanoseconds();
        Transport.outputStale = NO;
        if (!Transport.localServer) {
            MSHFHubStartTimer();
        }
        MSHFHubSubscribe();
    } else if (Transport.localServer) {
        Transport.localServer->unsubscribe(Transport.clientSessionID);
    } else {
        dispatch_source_cancel(Transport.timer);
        Transport.timer = nil;
        if (Transport.socketDescriptor >= 0) {
            MSHFHubSend(MSHFMessageTypeUnsubscribe, NULL, 0);
        }
        MSHFHubCloseSocket();
    }
}

#pragma mark - Views

@implementation MSHFAudioHub

+ (instancetype)sharedHub {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      MSHFHub = [[self alloc] init];
    });
    return MSHFHub;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const MSHFLocalServer *(*getLocalServer)(void) =
            (const MSHFLocalServer *(*)(void))dlsym(RTLD_DEFAULT,
                                                    MSHF_LOCAL_SERVER_SYMBOL);
        Transport.localServer = getLocalServer ? getLocalServer() : NULL;
        Transport.queue = dispatch_queue_create_with_target(
            "com.ryannair05.libmitsuha6.audiohub", DISPATCH_QUEUE_SERIAL,
            Transport.localServer ? Transport.localServer->queue
                                  : DISPATCH_TARGET_QUEUE_DEFAULT);
        arc4random_buf(&Transport.clientSessionID,
                       sizeof(Transport.clientSessionID));
        Transport.clientSessionID |= 1;

        _displayLink = [CADisplayLink displayLinkWithTarget:self
                                                   selector:@selector(mshf_displayDidRefresh:)];
        _displayLink.paused = YES;
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop
                           forMode:NSRunLoopCommonModes];
    }
    return self;
}

/// Hands new audio to the views and draws them all in one commit.
- (void)mshf_displayDidRefresh:(CADisplayLink *)link {
    MSHFFeatureFrame frame;
    os_unfair_lock_lock(&Latest.lock);
    const BOOL isNew = Latest.valid && Latest.generation != _drawnGeneration;
    if (isNew) {
        frame = Latest.frame;
    }
    const CFTimeInterval arrival =
        (CFTimeInterval)Latest.nanoseconds / NSEC_PER_SEC;
    _drawnGeneration = Latest.generation;
    os_unfair_lock_unlock(&Latest.lock);

    // Audio can fade a view in, so it comes before the transaction without actions.
    for (NSUInteger index = 0; index < _viewHighWater; ++index) {
        MSHFView *view = _views[index];
        if (view.mshf_isPreviewing) {
            [view mshf_receivePreviewAtTime:link.targetTimestamp];
        } else if (isNew && view.isMSHFRunning) {
            [view mshf_receiveFrame:&frame time:arrival];
        }
    }
    BOOL moving = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger index = 0; index < _viewHighWater; ++index) {
        moving |= [_views[index] mshf_drawAtTime:link.targetTimestamp];
    }
    [CATransaction commit];
    if (moving) {
        return;
    }

    BOOL shouldPause = NO;
    os_unfair_lock_lock(&Latest.lock);
    if (Latest.generation == _drawnGeneration) {
        Latest.drawing = NO;
        shouldPause = YES;
    }
    os_unfair_lock_unlock(&Latest.lock);
    if (shouldPause) {
        link.paused = YES;
    }
}

- (void)mshf_audioDidStop {
    for (NSUInteger index = 0; index < _viewHighWater; ++index) {
        MSHFView *view = _views[index];
        if (view.isMSHFRunning) {
            [view mshf_audioDidStop];
        }
    }
}

- (void)mshf_updateConfiguration {
    uint32_t mask = 0;
    float rate = 0;
    BOOL warm = NO;
    BOOL previewing = NO;
    NSUInteger highWater = 0;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = _views[index];
        if (!view) {
            continue;
        }
        highWater = index + 1;
        // All views draw at the rate of the fastest. The screen is composited that
        // often anyway, which is what costs.
        rate = MAX(rate, [view mshf_framesPerSecond]);
        previewing = previewing || view.mshf_isPreviewing;
        if (!view.isMSHFRunning) {
            continue;
        }
        mask |= view.audioFeatureMode == MSHFAudioFeatureModeSpectrum
                    ? MSHFFeatureMaskSpectrum
                    : MSHFFeatureMaskWaveform;
        warm = warm || view.keepsAudioCaptureWarm;
    }
    _viewHighWater = highWater;
    if (mask == 0) {
        MSHFHubInvalidateFrame();
    }
    if (highWater == 0) {
        os_unfair_lock_lock(&Latest.lock);
        Latest.drawing = NO;
        os_unfair_lock_unlock(&Latest.lock);
        _displayLink.paused = YES;
    } else {
        if (rate > 0) {
            _displayLink.preferredFrameRateRange =
                CAFrameRateRangeMake(rate, rate, rate);
        }
        if (previewing) {
            MSHFHubStartDrawing();
        }
    }

    dispatch_async(Transport.queue, ^{
      if (mask != 0) {
          Transport.featureMask = mask;
          Transport.featureRate =
              (uint16_t)lroundf(MIN(rate, MSHFHubMaximumFeatureRate));
          Transport.graceSeconds = warm ? 10 : 0;
      }
      MSHFHubSetSubscriptionActive(mask != 0);
    });
}

- (BOOL)registerView:(MSHFView *)view {
    NSUInteger freeSlot = NSNotFound;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *registered = _views[index];
        if (registered == view) {
            freeSlot = index;
            break;
        }
        if (!registered && freeSlot == NSNotFound) {
            freeSlot = index;
        }
    }
    if (freeSlot == NSNotFound) {
        return NO;
    }
    _views[freeSlot] = view;
    [self mshf_updateConfiguration];
    return YES;
}

- (void)unregisterView:(MSHFView *)view {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (_views[index] == view) {
            _views[index] = nil;
        }
    }
    [self mshf_updateConfiguration];
}

- (void)pruneDeallocatedViews {
    // Zeroing-weak slots are already nil after the view finishes deallocating.
    [self mshf_updateConfiguration];
}

- (void)viewConfigurationDidChange {
    if (_configurationUpdatePending) {
        return;
    }
    _configurationUpdatePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_configurationUpdatePending = NO;
      [self mshf_updateConfiguration];
    });
}

@end
