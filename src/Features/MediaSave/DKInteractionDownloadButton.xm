// DKInteractionDownloadButton.xm — 互动栏下载按钮：按钮插在分享行之后，
// 点一下 = 点赞 + 保存（视频存无水印主源，图文存当前图）；原生点赞按钮不动。

#import "DKInteractionDownloadButton.h"
#import "DouyinHeaders.h"
#import "DKInteractionAppearance.h"
#import "DKInteractionIconRules.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKMediaSaveRuntime.h"
#import "DKMediaSaveTask.h"
#import "DKMediaSelect.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 行高与原生按钮行一致（图标 44 + 间距 4 + 文字 16）。
static const CGFloat kDKDownloadRowHeight = 64.0;
static const CGFloat kDKDownloadIconSize = 44.0;

#pragma mark - 取当前作品

// 从视图沿响应链找播放控制器（Merge），取它的 model；找不到时再试响应链上带 awemeModel 的对象。
static id DKDownloadAwemeForView(UIView *view) {
    Class mergeClass = NSClassFromString(@"AWEDPlayerViewController_Merge");
    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if (mergeClass && [responder isKindOfClass:mergeClass]) {
            id model = DKMediaValue(responder, @"model");
            if ([model isKindOfClass:awemeClass]) return model;
        }
        id aweme = DKMediaValue(responder, @"awemeModel");
        if ([aweme isKindOfClass:awemeClass]) return aweme;
    }
    return nil;
}

// 下载按钮与点赞自动保存共用：视频取无水印主源，图文取当前图。
static NSArray<DKMediaSaveItem *> *DKDownloadItemsForAweme(id aweme) {
    if (!aweme) return @[];
    NSDictionary *dict = DKResolveAweme(aweme);
    if (DKSelectAwemeIsAlbum(dict)) return DKSelectAlbumItems(dict, NO);
    DKMediaSaveItem *item = DKSelectAwemeMain(dict);
    return item ? @[item] : @[];
}

static void DKDownloadSaveAweme(id aweme, UIView *view, NSString *source) {
    NSArray<DKMediaSaveItem *> *items = DKDownloadItemsForAweme(aweme);
    if (!items.count) return;
    DKMediaSaveRun(items, source, DKPromptSceneForResponder(view));
}

// 前置声明：点赞判断与点赞按钮查找（定义在后面），下载按钮点一下要先点赞再保存。
static BOOL DKDownloadLiked(id aweme, AWEFeedVideoButton *button);
static AWEFeedVideoButton *DKDownloadLikeButtonForView(UIView *view);
static void DKDownloadTriggerLike(AWEFeedVideoButton *button, UIView *view);
// 按钮和文字一起左右平移 offset（定义在后面，拖动手势要用）。
static void DKDownloadApplyOffset(UIButton *button, CGFloat offset);

// 拖动下载按钮用的关联对象键。
static char kDKDownloadPanKey;
static char kDKDownloadDragStartKey;
// 「下载」文字与图标顶部约束：隐藏文字时把图标在行里居中。
static char kDKDownloadLabelKey;
static char kDKDownloadTopKey;
// 左右拖动范围（pt）：向左最多 60，向右最多 10，避免把按钮拖出屏幕。
static const CGFloat kDKDownloadDragMinX = -60.0;
static const CGFloat kDKDownloadDragMaxX = 10.0;

// 下载按钮左右拖动的偏移（pt，正数向右），存在偏好里；默认 0。
static CGFloat DKDownloadOffsetX(void) {
    return (CGFloat)[NSUserDefaults.standardUserDefaults doubleForKey:DKKeyMediaSaveDownloadButtonOffsetX];
}
static void DKDownloadSetOffsetX(CGFloat offset) {
    [NSUserDefaults.standardUserDefaults setDouble:offset forKey:DKKeyMediaSaveDownloadButtonOffsetX];
}

#pragma mark - 下载按钮行

@interface DKDownloadButtonTarget : NSObject
- (void)downloadButtonTapped:(UIButton *)sender;
- (void)downloadButtonPanned:(UIPanGestureRecognizer *)pan;
@end

@implementation DKDownloadButtonTarget
- (void)downloadButtonTapped:(UIButton *)sender {
    DKMediaSaveHit(DKMediaSaveEntryDownloadButton);
    id aweme = DKDownloadAwemeForView(sender);
    // 点一下 = 点赞 + 保存：还没赞就先点赞（已赞就不动，避免点成取消赞），再保存。
    AWEFeedVideoButton *likeButton = DKDownloadLikeButtonForView(sender);
    if (likeButton && !DKDownloadLiked(aweme, likeButton)) {
        DKDownloadTriggerLike(likeButton, sender);
    }
    DKDownloadSaveAweme(aweme, sender, @"互动栏·下载按钮");
}

// 左右拖动下载按钮：按钮和文字一起平移，松手就把偏移记下来，下次还在这。
// 拖动时手势会取消点击，所以拖完不会误触发下载；只点不拖时手势不认，点击正常。
- (void)downloadButtonPanned:(UIPanGestureRecognizer *)pan {
    UIButton *button = (UIButton *)pan.view;
    if (!button) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(button, &kDKDownloadDragStartKey, @(DKDownloadOffsetX()),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *startNumber = objc_getAssociatedObject(button, &kDKDownloadDragStartKey);
    CGFloat start = startNumber ? startNumber.doubleValue : 0;
    CGPoint translation = [pan translationInView:button.superview];
    CGFloat offset = MAX(kDKDownloadDragMinX, MIN(kDKDownloadDragMaxX, start + translation.x));
    DKDownloadApplyOffset(button, offset);
    DKDownloadSetOffsetX(offset);
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled
        || pan.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(button, &kDKDownloadDragStartKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
@end

static DKDownloadButtonTarget *DKDownloadTarget(void) {
    static DKDownloadButtonTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [DKDownloadButtonTarget new]; });
    return target;
}

static UIView *DKDownloadRowInStack(AWEElementStackView *stack) {
    for (UIView *row in stack.arrangedSubviews) {
        if (row.tag == DKDownloadButtonRowTag) return row;
    }
    return nil;
}

static UIButton *DKDownloadButtonInRow(UIView *row) {
    for (UIView *subview in row.subviews) {
        if ([subview isKindOfClass:UIButton.class]) return (UIButton *)subview;
    }
    return nil;
}

static UILabel *DKDownloadLabelInRow(UIView *row) {
    for (UIView *subview in row.subviews) {
        if ([subview isKindOfClass:UILabel.class]) return (UILabel *)subview;
    }
    return nil;
}

// 按钮和「下载」文字一起左右平移 offset；玻璃圆盘是按钮的子视图，跟着按钮一起动。
static void DKDownloadApplyOffset(UIButton *button, CGFloat offset) {
    if (!button) return;
    button.transform = CGAffineTransformMakeTranslation(offset, 0);
    UILabel *label = DKDownloadLabelInRow(button.superview);
    if (label) label.transform = CGAffineTransformMakeTranslation(offset, 0);
}

// 开关开着时给下载按钮挂上拖动手势，关掉时摘掉；布局每次都调，开关随时生效。
static void DKDownloadUpdatePanGesture(UIButton *button) {
    if (!button) return;
    UIPanGestureRecognizer *pan = objc_getAssociatedObject(button, &kDKDownloadPanKey);
    if (DKPrefBool(DKKeyMediaSaveDownloadButtonDraggable)) {
        if (!pan) {
            pan = [[UIPanGestureRecognizer alloc] initWithTarget:DKDownloadTarget()
                                                          action:@selector(downloadButtonPanned:)];
            [button addGestureRecognizer:pan];
            objc_setAssociatedObject(button, &kDKDownloadPanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (pan) {
        [button removeGestureRecognizer:pan];
        objc_setAssociatedObject(button, &kDKDownloadPanKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static UIView *DKDownloadBuildRow(void) {
    UIView *row = [[UIView alloc] init];
    row.tag = DKDownloadButtonRowTag;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = @"下载";
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:32
                                                                                         weight:UIImageSymbolWeightRegular];
    UIImage *icon = [UIImage systemImageNamed:@"arrow.down.to.line" withConfiguration:config];
    [button setImage:icon forState:UIControlStateNormal];
    [button addTarget:DKDownloadTarget() action:@selector(downloadButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:button];

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = @"下载";
    label.font = [UIFont systemFontOfSize:11];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    [row addSubview:label];

    NSLayoutConstraint *top = [button.topAnchor constraintEqualToAnchor:row.topAnchor];
    // 文字与图标顶部约束记在按钮上，隐藏文字时把图标在行里居中（行高 64，图标 44，居中顶部留 10）。
    objc_setAssociatedObject(button, &kDKDownloadLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, &kDKDownloadTopKey, top, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:kDKDownloadRowHeight],
        top,
        [button.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
        [button.widthAnchor constraintEqualToConstant:kDKDownloadIconSize],
        [button.heightAnchor constraintEqualToConstant:kDKDownloadIconSize],
        [label.topAnchor constraintEqualToAnchor:button.bottomAnchor constant:4],
        [label.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
    ]];
    return row;
}

// 「下载」二字显隐：打开「隐藏下载文字」时只留图标，图标在行里居中；否则图标在上、文字在下。
static void DKDownloadApplyLabelVisibility(UIButton *button) {
    if (!button) return;
    UILabel *label = objc_getAssociatedObject(button, &kDKDownloadLabelKey);
    NSLayoutConstraint *top = objc_getAssociatedObject(button, &kDKDownloadTopKey);
    BOOL hide = DKPrefBool(DKKeyMediaSaveDownloadButtonHideLabel);
    if (label) label.hidden = hide;
    if (top) top.constant = hide ? (kDKDownloadRowHeight - kDKDownloadIconSize) / 2.0 : 0;
}

static void DKDownloadCollectButtons(UIView *root, NSMutableArray<UIButton *> *result) {
    if (!root) return;
    if ([root isKindOfClass:NSClassFromString(@"AWEFeedVideoButton")]) [result addObject:(UIButton *)root];
    for (UIView *subview in root.subviews) DKDownloadCollectButtons(subview, result);
}

// 分享行之后插入；找不到分享行时追加到末尾。
static void DKDownloadInsertRow(AWEElementStackView *stack, UIView *row) {
    NSUInteger at = stack.arrangedSubviews.count;
    for (NSUInteger i = 0; i < stack.arrangedSubviews.count; i++) {
        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
        DKDownloadCollectButtons(stack.arrangedSubviews[i], buttons);
        BOOL share = NO;
        for (UIButton *button in buttons) {
            if (DKInteractionIconSlotForName(DKMediaValue(button, @"imageNameString")) == DKInteractionIconShare) {
                share = YES;
                break;
            }
        }
        if (share) { at = i + 1; break; }
    }
    [stack insertArrangedSubview:row atIndex:at];
}

void DKInteractionDownloadButtonApplyStack(AWEElementStackView *stack) {
    if (!stack || !DKInteractionIsRightStack(stack)) return;
    UIView *row = DKDownloadRowInStack(stack);
    BOOL show = DKPrefBool(DKKeyMediaSaveDownloadButton)
        && DKPrefDisplayMode(DKKeyInteractionDisplay) != DKDisplayModeRemove;
    if (!show) {
        if (row) {
            [stack removeArrangedSubview:row];
            [row removeFromSuperview];
        }
        return;
    }
    if (!row) {
        row = DKDownloadBuildRow();
        DKDownloadInsertRow(stack, row);
    }
    UIButton *button = DKDownloadButtonInRow(row);
    if (button) {
        if (@available(iOS 26.0, *)) DKInteractionApplyGlassForCustomButton(button, button.imageView);
        DKDownloadUpdatePanGesture(button);
        DKDownloadApplyOffset(button, DKDownloadOffsetX());
        DKDownloadApplyLabelVisibility(button);
    }
}

#pragma mark - 点赞（下载按钮点一下 = 点赞 + 保存，原生点赞按钮不动）

// 爱心图片中心像素是不是红色：已赞是红实心爱心，未赞是白描边爱心（中心透明）。
static BOOL DKDownloadImageCenterIsRed(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) return NO;
    size_t width = CGImageGetWidth(cgImage), height = CGImageGetHeight(cgImage);
    if (width < 4 || height < 4) return NO;
    size_t x = width / 2, y = height / 2;
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    if (!space) return NO;
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(-(CGFloat)x, -(CGFloat)y, (CGFloat)width, (CGFloat)height), cgImage);
    CGContextRelease(context);
    return pixel[3] > 100 && pixel[0] > 150 && pixel[0] > pixel[1] + 50 && pixel[0] > pixel[2] + 50;
}

// 已赞判定：模型 digged、爱心图标名、爱心图片颜色，三者任一成立即为已赞。
// 图标名可能随抖音改名失效，digged 也可能取不到，图片颜色是最后的兜底。
static BOOL DKDownloadLiked(id aweme, AWEFeedVideoButton *button) {
    id digged = DKMediaValue(aweme, @"digged");
    if ([digged respondsToSelector:@selector(boolValue)] && [digged boolValue]) return YES;
    if (!button) return NO;
    DKInteractionIconSlot slot = DKInteractionIconSlotForName(DKMediaValue(button, @"imageNameString"));
    if (slot == DKInteractionIconLikeAfter) return YES;
    if (DKDownloadImageCenterIsRed(button.imageView.image)) return YES;
    return NO;
}

// 从任一视图找到它所在右侧栈里的点赞按钮（第一个按钮）；找不到返回 nil。
static AWEFeedVideoButton *DKDownloadLikeButtonForView(UIView *view) {
    if (!view) return nil;
    Class stackClass = NSClassFromString(@"AWEElementStackView");
    UIView *walker = view;
    while (walker && (!stackClass || ![walker isKindOfClass:stackClass])) walker = walker.superview;
    if (!walker || !DKInteractionIsRightStack((AWEElementStackView *)walker)) return nil;
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    DKDownloadCollectButtons(walker, buttons);
    return (AWEFeedVideoButton *)buttons.firstObject;
}

// 点一下点赞：0.7.10 只调 sendActionsForControlEvents 没生效——
// 抖音的点赞按钮不一定走 UIControl 的 TouchUpInside（之前的点赞自动保存钩 sendAction 也没触发）。
// 所以先把按钮上所有已注册的 target-action（所有事件）各触发一次；
// 一个都没找到时，改走双击点赞入口 onPlayer:didDoubleClick:（双击视频就是点赞）。
static void DKDownloadTriggerLike(AWEFeedVideoButton *button, UIView *view) {
    if (!button) return;
    NSMutableSet<NSString *> *called = [NSMutableSet set];
    for (id target in button.allTargets) {
        for (UIControlEvents event = 1; event <= (1 << 12); event <<= 1) {
            NSArray *actions = [button actionsForTarget:target forControlEvent:event];
            for (NSString *actionName in actions) {
                NSString *key = [NSString stringWithFormat:@"%@|%@", target, actionName];
                if ([called containsObject:key]) continue;
                [called addObject:key];
                SEL action = NSSelectorFromString(actionName);
                if ([target respondsToSelector:action]) {
                    @try {
                        [button sendAction:action to:target forEvent:nil];
                    } @catch (__unused NSException *e) {}
                }
            }
        }
    }
    // 一个 action 都没找到，说明点赞不是走 UIControl 的，改走双击点赞入口。
    if (!called.count) {
        UIViewController *interaction = DKPlayInteractionControllerForView(view);
        if (interaction && [interaction respondsToSelector:@selector(onPlayer:didDoubleClick:)]) {
            // player 取响应链上的播放控制器（Merge），event 传 nil。
            id player = nil;
            Class mergeClass = NSClassFromString(@"AWEDPlayerViewController_Merge");
            for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
                if (mergeClass && [responder isKindOfClass:mergeClass]) { player = responder; break; }
            }
            @try {
                [interaction performSelector:@selector(onPlayer:didDoubleClick:) withObject:player withObject:nil];
            } @catch (__unused NSException *e) {}
        }
    }
}

%ctor {
    DKSettingsRegister(DKKeyMediaSaveDownloadButton, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDownloadButton, @"下载按钮",
                            @"在右侧互动按钮栏（分享按钮下方）加一个下载按钮，点一下 = 点赞 + 保存：视频存无水印主源，图文存当前图；已经赞过的不重复点赞。原生点赞按钮不动。");
    });
    DKSettingsRegister(DKKeyMediaSaveDownloadButtonDraggable, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDownloadButtonDraggable, @"拖动下载按钮",
                            @"打开后可以左右拖动下载按钮，调到和原生按钮对齐的位置；松手就记住，下次还在这。");
    });
    DKSettingsRegister(DKKeyMediaSaveDownloadButtonHideLabel, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDownloadButtonHideLabel, @"隐藏下载文字",
                            @"隐藏下载按钮下方的「下载」二字，只留图标；图标会在行里居中。");
    });

    // 下载按钮行由 DKInteractionAppearanceApplyStack 直接调用，随编译进包，无需方法挂钩。
    DKMediaSaveInstalled(DKMediaSaveEntryDownloadButton, YES);
}
