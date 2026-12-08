#import "Tweak.h"

static CGFloat videoAspectRatio = 16/9;
static BOOL isZoomedToFill = NO;
static BOOL isEngagementPanelVisible = NO;
static BOOL isEngagementPanelViewControllerRemoved = NO;
static UIView *renderingView; // MLHAMSBDLSampleBufferRenderingView *
static __weak YTPlayerView *mainPlayerView;
static BOOL shouldConstrain = NO;
static NSLayoutConstraint *widthConstraint, *heightConstraint, *centerXConstraint, *centerYConstraint;

static void DEMC_setUpRenderingView(YTPlayerView *playerView);
static void DEMC_activateConstraints();
static void DEMC_deactivateConstraints();
static void DEMC_centerRenderingView();
static void DEMC_avoidCameraHole();
static BOOL DEMC_isAvoidingCameraHole();

%hook YTPlayerViewController
- (void)viewDidAppear:(BOOL)animated {
    if (![self.parentViewController isKindOfClass:NSClassFromString(@"YTInlineMutedPlaybackWatchViewController")])
        DEMC_setUpRenderingView([self playerView]);
    if (IS_ENABLED(kTweak)) {
        YTMainAppVideoPlayerOverlayViewController *activeVideoPlayerOverlay = [self activeVideoPlayerOverlay];
        // Must check class since YTInlineMutedPlaybackPlayerOverlayViewController doesn't have -(BOOL)isFullscreen
        if ([activeVideoPlayerOverlay isKindOfClass:%c(YTMainAppVideoPlayerOverlayViewController)] &&
            [activeVideoPlayerOverlay isFullscreen] && !isZoomedToFill && !isEngagementPanelVisible)
            DEMC_activateConstraints();
    }
    %orig;
}
// New video played
- (void)playbackController:(id)playbackController didActivateVideo:(id)video withPlaybackData:(id)playbackData {
    %orig;
    if ([self.parentViewController isKindOfClass:NSClassFromString(@"YTInlineMutedPlaybackWatchViewController")]) return;
    DEMC_setUpRenderingView([self playerView]);
    isEngagementPanelVisible = NO;
    isEngagementPanelViewControllerRemoved = NO;
    if ([[self activeVideoPlayerOverlay] isFullscreen])
        // New video played while in full screen (landscape)
        // Activate since new videos played in full screen aren't zoomed-to-fill by default
        // (i.e. the notch/Dynamic Island will cut into content when playing a new video in full screen)
        DEMC_activateConstraints();
    else if (![self isCurrentVideoVertical] && ((YTPlayerView *)[self playerView]).userInteractionEnabled)
        DEMC_deactivateConstraints();
}
- (void)setPlayerViewLayout:(int)layout {
    %orig;
    if (![[self activeVideoPlayerOverlay] isKindOfClass:%c(YTMainAppVideoPlayerOverlayViewController)])
        return;
    DEMC_setUpRenderingView([self playerView]);
    // The camera is only in the way in full screen
    if (layout != 3 && DEMC_isAvoidingCameraHole())
        DEMC_deactivateConstraints();
    switch (layout) {
    case 1: // Mini bar
        break;
    case 2:
        DEMC_deactivateConstraints();
        break;
    case 3: // Fullscreen
        if (!isZoomedToFill && !isEngagementPanelVisible)
            DEMC_activateConstraints();
        break;
    default:
        break;
    }
}
%end

#pragma mark - Retrieve video aspect ratio

%hook YTPlayerView
- (void)setRenderingView:(UIView *)view {
    %orig;
    if (self == mainPlayerView)
        DEMC_setUpRenderingView(self);
}
- (void)setAspectRatio:(CGFloat)aspectRatio {
    %orig;
    videoAspectRatio = aspectRatio;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    %orig;
    // Rotation and folding move the camera hole
    if (widthConstraint.active && [self renderingView] == renderingView)
        DEMC_avoidCameraHole();
}
%end

#pragma mark - Detect zoom to fill

%hook YTVideoFreeZoomOverlayView // This hook will be used if pinch to zoom is available
- (void)didRecognizePinch:(UIPinchGestureRecognizer *)pinchGestureRecognizer {
    DEMC_deactivateConstraints();
    %orig;
}
- (void)showLabelForSnapState:(NSInteger)snapState {
    if (snapState == 0) { // Original
        isZoomedToFill = NO;
        DEMC_activateConstraints();
    } else if (snapState == 1) { // Zoomed to fill
        isZoomedToFill = YES;
        // No need to deactivate constraints as it's already done in -(void)didRecognizePinch:(UIPinchGestureRecognizer *)
    }
    %orig;
}
%end

%hook YTVideoZoomOverlayView // This hook will be used if pinch to zoom is unavailable
- (void)didRecognizePinch:(UIPinchGestureRecognizer *)pinchGestureRecognizer {
    DEMC_deactivateConstraints();
    %orig;
}
- (void)showLabelForSnapState:(NSInteger)snapState {
    if (snapState == 0) {
        isZoomedToFill = NO;
        DEMC_activateConstraints();
    } else if (snapState == 1) {
        isZoomedToFill = YES;
    }
    %orig;
}
%end

#pragma mark - Mini bar dismiss

%hook YTWatchMiniBarViewController
- (void)dismissMiniBarWithVelocity:(CGFloat)velocity gestureType:(int)gestureType {
    %orig;
    isZoomedToFill = NO; // YouTube undoes zoom-to-fill when mini bar is dismissed
}
- (void)dismissMiniBarWithVelocity:(CGFloat)velocity gestureType:(int)gestureType skipShouldDismissCheck:(BOOL)skipShouldDismissCheck {
    %orig;
    isZoomedToFill = NO;
}
%end

#pragma mark - Engagement panels

%hook YTMainAppEngagementPanelViewController
// Engagement panel (comment, description, etc.) about to show up
- (void)viewWillAppear:(BOOL)animated {
    if ([self isPeekingSupported]) {
        // Shorts (only Shorts support peeking, I think)
    } else {
        // Everything else
        isEngagementPanelVisible = YES;
        if ([self isLandscapeEngagementPanel]) {
            DEMC_deactivateConstraints();
        }
    }
    %orig;
}
%end

%hook YTEngagementPanelContainerViewController
// Engagement panel about to dismiss
- (void)notifyEngagementPanelContainerControllerWillHideFinalPanel {
    // Crashes if plays new video while in full screen causing engagement panel dismissal
    // Must check if engagement panel was dismissed because new video played
    // (i.e. if -(void)removeEngagementPanelViewControllerWithIdentifier:(id) was called prior)
    if (![self isPeekingSupported] && !isEngagementPanelViewControllerRemoved) {
        isEngagementPanelVisible = NO;
        if (([self respondsToSelector:@selector(isWatchLandscapeEngagementPanel)] ? self.watchLandscapeEngagementPanel : self.landscapeEngagementPanel) && !isZoomedToFill) {
            DEMC_activateConstraints();
        }
    }
    %orig;
}
- (void)removeEngagementPanelViewControllerWithIdentifier:(id)identifier {
    // Usually called when engagement panel is open & new video is played or mini bar is dismissed
    isEngagementPanelViewControllerRemoved = YES;
    %orig;
}
%end

#pragma mark - Constructor

%ctor {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{kAvoidCameraHole: @YES}];
    constant = [[NSUserDefaults standardUserDefaults] floatForKey:kSafeAreaConstant];
    if (constant == 0) { // First launch probably
        constant = DEFAULT_CONSTANT;
        [[NSUserDefaults standardUserDefaults] setFloat:constant forKey:kSafeAreaConstant];
    }
    %init;
}

#pragma mark - Functions

static void DEMC_setUpRenderingView(YTPlayerView *playerView) {
    UIView *renderingViewContainer = [playerView valueForKey:@"_renderingViewContainer"];
    UIView *view = [playerView renderingView];
    mainPlayerView = playerView;
    if (view != renderingView)
        renderingView.translatesAutoresizingMaskIntoConstraints = YES;
    widthConstraint.active = heightConstraint.active = centerXConstraint.active = centerYConstraint.active = NO;
    widthConstraint = heightConstraint = centerXConstraint = centerYConstraint = nil;
    renderingView = view;
    if (![renderingView isDescendantOfView:renderingViewContainer]) {
        renderingView = nil;
        return;
    }
    if (IS_ENABLED(kDisableAmbientMode)) {
        playerView.backgroundColor = [UIColor blackColor];;
        renderingViewContainer.backgroundColor = [UIColor blackColor];
        renderingView.backgroundColor = [UIColor blackColor];
    } else {
        playerView.backgroundColor = [UIColor blackColor];
        renderingViewContainer.backgroundColor = nil;
        renderingView.backgroundColor = nil;
    }
    if (IS_ENABLED(kTweak)) {
        if (DEMC_isAvoidingCameraHole()) {
            widthConstraint = [renderingView.widthAnchor constraintEqualToConstant:0];
            heightConstraint = [renderingView.heightAnchor constraintEqualToConstant:0];
        } else {
            widthConstraint = [renderingView.widthAnchor constraintEqualToAnchor:renderingViewContainer.safeAreaLayoutGuide.widthAnchor constant:constant];
            heightConstraint = [renderingView.heightAnchor constraintEqualToAnchor:renderingViewContainer.safeAreaLayoutGuide.heightAnchor constant:constant];
        }
        centerXConstraint = [renderingView.centerXAnchor constraintEqualToAnchor:renderingViewContainer.centerXAnchor];
        centerYConstraint = [renderingView.centerYAnchor constraintEqualToAnchor:renderingViewContainer.centerYAnchor];
        if (IS_ENABLED(kColorViews)) {
            playerView.backgroundColor = [UIColor blueColor];
            renderingViewContainer.backgroundColor = [UIColor greenColor];
            renderingView.backgroundColor = [UIColor redColor];
        }
    }
    if (shouldConstrain)
        DEMC_activateConstraints();
}

static void DEMC_activateConstraints() {
    if (!IS_ENABLED(kTweak)) return;
    shouldConstrain = YES;
    if (videoAspectRatio < THRESHOLD && !IS_ENABLED(kEnableForAllVideos) && !DEMC_isAvoidingCameraHole()) {
        DEMC_deactivateConstraints();
        return;
    }
    // NSLog(@"activate");
    DEMC_centerRenderingView();
    renderingView.translatesAutoresizingMaskIntoConstraints = NO;
    widthConstraint.active = YES;
    heightConstraint.active = YES;
    DEMC_avoidCameraHole();
}

static void DEMC_deactivateConstraints() {
    if (!IS_ENABLED(kTweak)) return;
    shouldConstrain = NO;
    // NSLog(@"deactivate");
    if (DEMC_isAvoidingCameraHole())
        widthConstraint.active = heightConstraint.active = centerXConstraint.active = centerYConstraint.active = NO;
    renderingView.translatesAutoresizingMaskIntoConstraints = YES;
}

static void DEMC_centerRenderingView() {
    centerXConstraint.active = YES;
    centerYConstraint.active = YES;
}

static BOOL DEMC_isAvoidingCameraHole() {
    if (@available(iOS 27.1, *))
        return IS_ENABLED(kAvoidCameraHole);
    return NO;
}

static CGRect DEMC_fitAvoidingHole(CGRect bounds, CGRect hole, CGFloat ratio) {
    CGFloat width = MIN(bounds.size.width, bounds.size.height * ratio);
    CGRect centered = CGRectMake(CGRectGetMidX(bounds) - width / 2, CGRectGetMidY(bounds) - width / ratio / 2, width, width / ratio);
    if (!CGRectIntersectsRect(centered, hole)) return centered;

    CGRect sides[] = {
        CGRectMake(CGRectGetMinX(bounds), CGRectGetMinY(bounds), CGRectGetMinX(hole) - CGRectGetMinX(bounds), bounds.size.height), // left
        CGRectMake(CGRectGetMaxX(hole), CGRectGetMinY(bounds), CGRectGetMaxX(bounds) - CGRectGetMaxX(hole), bounds.size.height), // right
        CGRectMake(CGRectGetMinX(bounds), CGRectGetMinY(bounds), bounds.size.width, CGRectGetMinY(hole) - CGRectGetMinY(bounds)), // top
        CGRectMake(CGRectGetMinX(bounds), CGRectGetMaxY(hole), bounds.size.width, CGRectGetMaxY(bounds) - CGRectGetMaxY(hole)), // bottom
    };
    CGRect best = CGRectZero;
    for (int i = 0; i < 4; i++) {
        CGRect side = sides[i];
        CGFloat w = MIN(side.size.width, side.size.height * ratio), h = w / ratio;
        if (w <= best.size.width) continue;
        CGFloat x = MIN(MAX(CGRectGetMidX(bounds) - w / 2, side.origin.x), side.origin.x + side.size.width - w);
        CGFloat y = MIN(MAX(CGRectGetMidY(bounds) - h / 2, side.origin.y), side.origin.y + side.size.height - h);
        best = CGRectMake(x, y, w, h);
    }
    return best;
}

static void DEMC_avoidCameraHole() {
    if (!DEMC_isAvoidingCameraHole()) return;
    UIView *playerView = mainPlayerView;
    CGRect bounds = playerView.bounds;
    if (CGRectIsEmpty(bounds) || videoAspectRatio <= 0) return;

    CGRect hole = CGRectNull;
    if (@available(iOS 27.1, *)) {
        BOOL leaveSpace = IS_ENABLED(kSpaceAroundCamera);
        for (UIViewReservedRegion *region in [playerView reservedRegionsOfKind:[%c(UIViewReservedRegionKind) occlusionRegionKind]]) {
            CGRect rect = leaveSpace ? region.frame : UIEdgeInsetsInsetRect(region.frame, region.margins);
            if (!CGRectIntersectsRect(rect, bounds)) continue;
            CGFloat area = rect.size.width * rect.size.height, holeArea = hole.size.width * hole.size.height;
            if (CGRectIsNull(hole) || (leaveSpace ? area > holeArea : area < holeArea))
                hole = rect;
        }
    }

    CGRect video = DEMC_fitAvoidingHole(bounds, hole, videoAspectRatio);
    widthConstraint.constant = video.size.width;
    heightConstraint.constant = video.size.height;
    centerXConstraint.constant = CGRectGetMidX(video) - CGRectGetMidX(bounds);
    centerYConstraint.constant = CGRectGetMidY(video) - CGRectGetMidY(bounds);
}

void DEMC_showSnackBar(NSString *text) {
    YTHUDMessage *message = [%c(YTHUDMessage) messageWithText:text];
    GOOHUDManagerInternal *manager = [%c(GOOHUDManagerInternal) sharedInstance];
    [manager showMessageMainThread:message];
}

NSBundle *DEMC_getTweakBundle() {
    static NSBundle *bundle = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bundlePath = [[NSBundle mainBundle] pathForResource:@"DontEatMyContent" ofType:@"bundle"];
        if (bundlePath)
            bundle = [NSBundle bundleWithPath:bundlePath];
        else // Rootless
            bundle = [NSBundle bundleWithPath:ROOT_PATH_NS(@"/Library/Application Support/DontEatMyContent.bundle")];
    });
    return bundle;
}