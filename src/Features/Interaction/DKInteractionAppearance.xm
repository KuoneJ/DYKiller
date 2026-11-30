// DKInteractionAppearance.xm — 视频右侧互动按钮、头像和听音乐组件的外观定制。

#import "DKInteractionAppearance.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKGlassFlexView.h"
#import "DKGlassGuard.h"
#import "DKInteractionDownloadButton.h"
#import "DKKeys.h"
#import "DKProgressTime.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

#import <objc/runtime.h>

static NSHashTable<AWEElementStackView *> *gDKInteractionStacks;

// 互动按钮液态玻璃的关联对象键。
static char kDKInteractionGlassKey;
static char kDKInteractionGlassClearKey;
static char kDKInteractionGlassStyleKey;
// 关注加号的玻璃：存在头像容器上，用单独的 key 与头像圆盘区分。
static char kDKInteractionGlassFollowKey;
// 补挂重试：已补挂次数与是否已有一次补挂在等。
static char kDKInteractionGlassRetryKey;
static char kDKInteractionGlassRetryPendingKey;
// 当前已作用在栈上的玻璃左移量（pt），用于从已平移的 frame 反推未平移的右缘。
static char kDKInteractionGlassShiftKey;

#pragma mark - 取值

static id DKInteractionValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSInteger DKInteractionStoredInteger(NSString *key, NSInteger defaultValue) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return raw ? [raw integerValue] : defaultValue;
}

static CGFloat DKInteractionAlpha(NSString *key) {
    return DKPrefFraction(key, 100);
}

static CGFloat DKInteractionScale(NSString *key) {
    return DKAdjustValue(key) / 100.0;
}

// 设置的上移量；视频时长显示在进度条上方时至少为它要的让位高度。view 为右侧栈或进度条容器。
static CGFloat DKInteractionOffset(UIView *view) {
    return MAX(DKAdjustValue(DKKeyInteractionOffset), DKProgressTimeLift(view));
}

static BOOL DKInteractionGeometryActive(UIView *view) {
    return DKInteractionOffset(view) != 0
        || DKInteractionScale(DKKeyInteractionScale) != 1.0
        || DKInteractionScale(DKKeyAvatarScale) != 1.0
        || DKInteractionScale(DKKeyMusicScale) != 1.0;
}

#pragma mark - 视图识别

static BOOL DKInteractionIsClass(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    return cls && [view isKindOfClass:cls];
}

static BOOL DKInteractionContainsClass(UIView *view, NSString *className) {
    if (!view) return NO;
    if (DKInteractionIsClass(view, className)) return YES;
    for (UIView *subview in view.subviews) {
        if (DKInteractionContainsClass(subview, className)) return YES;
    }
    return NO;
}

static NSUInteger DKInteractionCountClass(UIView *view, NSString *className) {
    if (!view) return 0;
    NSUInteger count = DKInteractionIsClass(view, className) ? 1 : 0;
    for (UIView *subview in view.subviews) count += DKInteractionCountClass(subview, className);
    return count;
}

static void DKInteractionCollectViews(UIView *root, NSString *className, NSMutableArray<UIView *> *result) {
    if (!root) return;
    if (DKInteractionIsClass(root, className)) [result addObject:root];
    for (UIView *subview in root.subviews) DKInteractionCollectViews(subview, className, result);
}

BOOL DKInteractionIsRightStack(AWEElementStackView *stack) {
    if (!stack || !DKPlayInteractionControllerForView(stack)) return NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionListenFeedView")) return YES;

    NSUInteger buttons = DKInteractionCountClass(stack, @"AWEFeedVideoButton");
    BOOL hasLeftAnchor = DKInteractionContainsClass(stack, @"AWEFeedAnchorContainerView");
    return buttons >= 2 && !hasLeftAnchor;
}

// 听音乐组件：AWEMusicCoverButton 的父视图，覆盖听抖音、拍同款、音乐详情唱片、玩同款等样式。
static void DKInteractionCollectMusic(UIView *stack, NSMutableArray<UIView *> *result) {
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEMusicCoverButton", covers);
    for (UIView *cover in covers) {
        UIView *music = cover.superview;
        if (music && music != stack && ![result containsObject:music]) [result addObject:music];
    }
}

// 冷启动静音播放时，音乐组件位置显示「取消静音」按钮；它跟随听音乐的缩放与透明度，不受显示方式影响。
static void DKInteractionCollectMute(UIView *stack, NSMutableArray<UIView *> *result) {
    DKInteractionCollectViews(stack, @"AFDCancelMuteAwemeView", result);
}

static void DKInteractionCollectClickTargets(UIView *stack, NSMutableArray<UIView *> *result) {
    if (DKPrefDisplayMode(DKKeyInteractionDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectViews(stack, @"AWEFeedVideoButton", result);
    }
    if (DKPrefDisplayMode(DKKeyAvatarDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", result);
    }
    if (DKPrefDisplayMode(DKKeyMusicDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectMusic(stack, result);
    }
}

#pragma mark - 目标应用

static UIImageView *DKInteractionButtonImage(AWEFeedVideoButton *button) {
    id image = DKInteractionValue(button, @"buttonImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    image = DKInteractionValue(button, @"aweImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    // 点赞按钮里除了图标还可能有动画用的占位图：取面积最大的那张，避开零尺寸占位。
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKInteractionCollectViews(button, @"UIImageView", images);
    UIImageView *largest = nil;
    CGFloat largestArea = 0;
    for (UIImageView *candidate in images) {
        CGFloat area = CGRectGetWidth(candidate.bounds) * CGRectGetHeight(candidate.bounds);
        if (area > largestArea) { largestArea = area; largest = candidate; }
    }
    return largest;
}

static UILabel *DKInteractionButtonLabel(AWEFeedVideoButton *button) {
    id label = DKInteractionValue(button, @"label");
    if ([label isKindOfClass:UILabel.class]) return label;
    label = DKInteractionValue(button, @"buttonLabel");
    if ([label isKindOfClass:UILabel.class]) return label;
    for (UIView *subview in button.subviews) {
        if ([subview isKindOfClass:UILabel.class] && !subview.hidden) return (UILabel *)subview;
    }
    return nil;
}

static void DKInteractionApplyButton(AWEFeedVideoButton *button) {
    if (!button) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyInteractionDisplay);
    CGFloat visibleFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionIconAlpha) : 0.0;
    CGFloat labelFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionLabelAlpha) : 0.0;
    DKAdjustAlpha(DKInteractionButtonImage(button), visibleFactor);
    DKAdjustAlpha(DKInteractionButtonLabel(button), labelFactor);
}

#pragma mark - 互动液态玻璃

// 玻璃圆盘比图标每边大 7pt（图标约 40pt，圆盘约 54pt）；头像与音乐圆盘每边大 4pt。
static const CGFloat kDKInteractionGlassPadding = 7.0;
static const CGFloat kDKInteractionGlassRoundPadding = 4.0;

static BOOL DKInteractionGlassEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyInteractionGlass);
}

static BOOL DKInteractionGlassUsesClear(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyInteractionGlassClear);
}

static void DKInteractionRemoveGlass(UIView *owner) {
    DKGlassFlexView *glass = objc_getAssociatedObject(owner, &kDKInteractionGlassKey);
    if (!glass) return;
    [glass removeFromSuperview];
    objc_setAssociatedObject(owner, &kDKInteractionGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(owner, &kDKInteractionGlassClearKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(owner, &kDKInteractionGlassStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 锚视图还没排好（宽高 < 8pt）通常只是图标异步加载中的一瞬间：先保留已有圆盘，
// 0.3 秒后对整栈补跑一次布局；最多补 3 次，仍无效再摘掉。同一 owner 同时只排一发补挂。
static void DKInteractionScheduleGlassRetry(UIView *owner) {
    if (!owner) return;
    NSNumber *pending = objc_getAssociatedObject(owner, &kDKInteractionGlassRetryPendingKey);
    if (pending && pending.boolValue) return;
    NSNumber *countNum = objc_getAssociatedObject(owner, &kDKInteractionGlassRetryKey);
    NSInteger count = countNum ? countNum.integerValue : 0;
    if (count >= 3) {
        objc_setAssociatedObject(owner, &kDKInteractionGlassRetryKey, @(0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInteractionRemoveGlass(owner);
        return;
    }
    objc_setAssociatedObject(owner, &kDKInteractionGlassRetryKey, @(count + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(owner, &kDKInteractionGlassRetryPendingKey, @(YES), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(owner, &kDKInteractionGlassRetryPendingKey, @(NO), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!owner.window) return;
        Class stackClass = NSClassFromString(@"AWEElementStackView");
        UIView *view = owner;
        while (view && (!stackClass || ![view isKindOfClass:stackClass])) view = view.superview;
        if (view) DKInteractionAppearanceApplyStack((AWEElementStackView *)view);
    });
}

// 在锚视图正后方挂一层液态玻璃圆盘：圆盘不参与触摸，触摸由 flexSource 接收并驱动动效。
// 尺寸在布局后才有效，effect 必须在 frame 非零后才写入，否则系统不建材质层。
static void DKInteractionApplyGlassDisc(UIView *owner, UIView *anchorView, UIView *flexSource,
                                        NSString *displayKey, CGFloat padding) API_AVAILABLE(ios(26.0)) {
    if (!owner) return;
    if (!DKInteractionGlassEnabled()
        || DKPrefDisplayMode(displayKey) != DKDisplayModeShow) {
        DKInteractionRemoveGlass(owner);
        return;
    }
    if (!anchorView || !anchorView.superview) {
        DKInteractionRemoveGlass(owner);
        return;
    }
    CGRect anchorFrame = anchorView.frame;
    if (CGRectGetWidth(anchorFrame) < 8.0 || CGRectGetHeight(anchorFrame) < 8.0) {
        DKInteractionScheduleGlassRetry(owner);
        return;
    }
    CGFloat side = MAX(CGRectGetWidth(anchorFrame), CGRectGetHeight(anchorFrame)) + 2 * padding;
    CGRect frame = CGRectMake(CGRectGetMidX(anchorFrame) - side / 2.0,
                              CGRectGetMidY(anchorFrame) - side / 2.0,
                              side, side);
    DKGlassFlexView *glass = objc_getAssociatedObject(owner, &kDKInteractionGlassKey);
    if (!glass) {
        glass = [[DKGlassFlexView alloc] initWithEffect:nil];
        glass.userInteractionEnabled = NO;
        glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        glass.flexSourceView = flexSource ?: owner;
        objc_setAssociatedObject(owner, &kDKInteractionGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
    UIView *host = anchorView.superview;
    if (glass.superview != host
        || [host.subviews indexOfObject:glass] > [host.subviews indexOfObject:anchorView]) {
        [host insertSubview:glass belowSubview:anchorView];
    }
    BOOL clear = DKInteractionGlassUsesClear();
    // 参考图里的圆盘是亮面磨砂：视频底是暗的，跟着深色模式渲染会糊成一片看不出；
    // 固定用浅色渲染，模糊玻璃是亮面磨砂、清透玻璃是亮面透底。
    UIUserInterfaceStyle style = UIUserInterfaceStyleLight;
    NSNumber *appliedClear = objc_getAssociatedObject(owner, &kDKInteractionGlassClearKey);
    NSNumber *appliedStyle = objc_getAssociatedObject(owner, &kDKInteractionGlassStyleKey);
    if (!glass.effect || !appliedClear || appliedClear.boolValue != clear
        || !appliedStyle || appliedStyle.integerValue != style) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
            clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
        effect.tintColor = clear ? [UIColor colorWithWhite:1.0 alpha:0.25] : nil;
        effect.interactive = YES;
        glass.effect = effect;
        glass.overrideUserInterfaceStyle = style;
        objc_setAssociatedObject(owner, &kDKInteractionGlassClearKey, @(clear),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(owner, &kDKInteractionGlassStyleKey, @(style),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 挂上一次就把补挂计数清零，下次再遇到一瞬间没排好时重新补。
    objc_setAssociatedObject(owner, &kDKInteractionGlassRetryKey, @(0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 互动按钮：圆盘挂在图标后方。
static void DKInteractionApplyGlass(AWEFeedVideoButton *button) API_AVAILABLE(ios(26.0)) {
    if (!button) return;
    DKInteractionApplyGlassDisc(button, DKInteractionButtonImage(button), button,
                                DKKeyInteractionDisplay, kDKInteractionGlassPadding);
}

// 自定义按钮（如下载按钮）：与互动按钮相同的圆盘，行本身的显隐由调用方控制。
void DKInteractionApplyGlassForCustomButton(UIView *owner, UIView *anchorView) API_AVAILABLE(ios(26.0)) {
    if (!owner || !anchorView) return;
    DKInteractionApplyGlassDisc(owner, anchorView, owner,
                                DKKeyInteractionDisplay, kDKInteractionGlassPadding);
}

// 头像：圆盘挂在头像照片后方，取容器里最大的 UIImageView（关注小圆标比它小得多）。
static UIImageView *DKInteractionAvatarImage(AWEPlayInteractionUserProfileContainerView *avatar) {
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKInteractionCollectViews(avatar, @"UIImageView", images);
    UIImageView *largest = nil;
    CGFloat largestArea = 0;
    for (UIImageView *image in images) {
        CGFloat area = CGRectGetWidth(image.bounds) * CGRectGetHeight(image.bounds);
        if (area > largestArea) { largestArea = area; largest = image; }
    }
    return largest;
}

// 头像：圆盘挂在头像照片框后方。直接用图片框视图本身做锚，不在里面找 UIImageView：
// 头像照片是异步加载的，布局那一下里面的 imageView 可能还是 0 尺寸，取最大的图会取到
// 关注小标，圆盘就挂到小标后面去了，看起来像没加玻璃。找不到图片框时再回落到找图。
static UIView *DKInteractionAvatarPictureView(AWEPlayInteractionUserProfileContainerView *avatar) {
    NSMutableArray<UIView *> *pictures = [NSMutableArray array];
    DKInteractionCollectViews(avatar, @"AWEPlayInteractionUserProfilePictureView", pictures);
    return pictures.firstObject;
}

static void DKInteractionApplyGlassFollow(AWEPlayInteractionUserProfileContainerView *avatar) API_AVAILABLE(ios(26.0));

static void DKInteractionApplyGlassAvatar(AWEPlayInteractionUserProfileContainerView *avatar) API_AVAILABLE(ios(26.0)) {
    if (!avatar) return;
    UIView *picture = DKInteractionAvatarPictureView(avatar);
    if (picture) {
        DKInteractionApplyGlassDisc(avatar, picture, avatar,
                                    DKKeyAvatarDisplay, kDKInteractionGlassRoundPadding);
    } else {
        DKInteractionApplyGlassDisc(avatar, DKInteractionAvatarImage(avatar), avatar,
                                    DKKeyAvatarDisplay, kDKInteractionGlassRoundPadding);
    }
    DKInteractionApplyGlassFollow(avatar);
}

// 关注加号：圆盘挂在关注小标后方。小标本体通常是里面的按钮/图片，找不到时用整个小标视图。
static UIView *DKInteractionFollowBadge(AWEPlayInteractionUserProfileContainerView *avatar) {
    NSMutableArray<UIView *> *prompts = [NSMutableArray array];
    DKInteractionCollectViews(avatar, @"AWEPlayInteractionFollowPromptView", prompts);
    UIView *prompt = prompts.firstObject;
    if (!prompt) return nil;
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    DKInteractionCollectViews(prompt, @"UIButton", candidates);
    DKInteractionCollectViews(prompt, @"UIImageView", candidates);
    UIView *largest = nil;
    CGFloat largestArea = 0;
    for (UIView *candidate in candidates) {
        CGFloat area = CGRectGetWidth(candidate.bounds) * CGRectGetHeight(candidate.bounds);
        if (area > largestArea) { largestArea = area; largest = candidate; }
    }
    return largest ?: prompt;
}

static void DKInteractionRemoveGlassFollow(UIView *owner) {
    DKGlassFlexView *glass = objc_getAssociatedObject(owner, &kDKInteractionGlassFollowKey);
    if (!glass) return;
    [glass removeFromSuperview];
    objc_setAssociatedObject(owner, &kDKInteractionGlassFollowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 关注加号的玻璃存在头像容器上（与头像圆盘不同的 key），小标消失（已关注）时把圆盘一起摘掉。
// 小标是布局排出来的，尺寸没排好时跳过这一轮，下次布局再挂，不走补挂重试。
static void DKInteractionApplyGlassFollow(AWEPlayInteractionUserProfileContainerView *avatar) API_AVAILABLE(ios(26.0)) {
    if (!avatar) return;
    if (!DKInteractionGlassEnabled()
        || DKPrefDisplayMode(DKKeyAvatarDisplay) != DKDisplayModeShow) {
        DKInteractionRemoveGlassFollow(avatar);
        return;
    }
    UIView *badge = DKInteractionFollowBadge(avatar);
    if (!badge || !badge.superview) { DKInteractionRemoveGlassFollow(avatar); return; }
    CGRect anchorFrame = badge.frame;
    if (CGRectGetWidth(anchorFrame) < 8.0 || CGRectGetHeight(anchorFrame) < 8.0) return;
    CGFloat side = MAX(CGRectGetWidth(anchorFrame), CGRectGetHeight(anchorFrame)) + 2 * kDKInteractionGlassRoundPadding;
    CGRect frame = CGRectMake(CGRectGetMidX(anchorFrame) - side / 2.0,
                              CGRectGetMidY(anchorFrame) - side / 2.0,
                              side, side);
    DKGlassFlexView *glass = objc_getAssociatedObject(avatar, &kDKInteractionGlassFollowKey);
    if (!glass) {
        glass = [[DKGlassFlexView alloc] initWithEffect:nil];
        glass.userInteractionEnabled = NO;
        glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        glass.flexSourceView = badge;
        objc_setAssociatedObject(avatar, &kDKInteractionGlassFollowKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
    UIView *host = badge.superview;
    if (glass.superview != host
        || [host.subviews indexOfObject:glass] > [host.subviews indexOfObject:badge]) {
        [host insertSubview:glass belowSubview:badge];
    }
    BOOL clear = DKInteractionGlassUsesClear();
    NSNumber *appliedClear = objc_getAssociatedObject(avatar, &kDKInteractionGlassClearKey);
    NSNumber *appliedStyle = objc_getAssociatedObject(avatar, &kDKInteractionGlassStyleKey);
    if (!glass.effect || !appliedClear || appliedClear.boolValue != clear
        || !appliedStyle || appliedStyle.integerValue != UIUserInterfaceStyleLight) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
            clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
        effect.tintColor = clear ? [UIColor colorWithWhite:1.0 alpha:0.25] : nil;
        effect.interactive = YES;
        glass.effect = effect;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        objc_setAssociatedObject(avatar, &kDKInteractionGlassClearKey, @(clear),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(avatar, &kDKInteractionGlassStyleKey, @(UIUserInterfaceStyleLight),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 听音乐：圆盘挂在唱片按钮后方。
static void DKInteractionApplyGlassMusic(UIView *music) API_AVAILABLE(ios(26.0)) {
    if (!music) return;
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKInteractionCollectViews(music, @"AWEMusicCoverButton", covers);
    UIView *cover = covers.firstObject;
    if (!cover) { DKInteractionRemoveGlass(music); return; }
    DKInteractionApplyGlassDisc(music, cover, cover,
                                DKKeyMusicDisplay, kDKInteractionGlassRoundPadding);
}

static void DKInteractionApplyAvatar(AWEPlayInteractionUserProfileContainerView *avatar, CGSize outset) {
    if (!avatar) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyAvatarDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyAvatarAlpha) : 0.0;
    DKAdjustFade(avatar, factor, outset);
}

static void DKInteractionApplyMusic(UIView *music, CGSize outset) {
    if (!music) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyMusicDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyMusicAlpha) : 0.0;
    DKAdjustFade(music, factor, outset);
}

static void DKInteractionApplyMute(UIView *mute, CGSize outset) {
    DKAdjustFade(mute, DKInteractionAlpha(DKKeyMusicAlpha), outset);
}

static CGFloat DKInteractionRowScale(UIView *row) {
    if (row.tag == DKDownloadButtonRowTag) return DKInteractionScale(DKKeyInteractionScale);
    if (DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return DKInteractionScale(DKKeyAvatarScale);
    if (DKInteractionContainsClass(row, @"AWEMusicCoverButton")
        || DKInteractionContainsClass(row, @"AFDCancelMuteAwemeView")) return DKInteractionScale(DKKeyMusicScale);
    if (DKInteractionContainsClass(row, @"AWEFeedVideoButton")) return DKInteractionScale(DKKeyInteractionScale);
    return 1.0;
}

static CGFloat DKInteractionRowContentBottom(UIView *row) {
    CGFloat bottom = CGRectGetMinY(row.bounds);
    BOOL found = NO;
    for (UIView *subview in row.subviews) {
        if (subview.hidden || CGRectIsEmpty(subview.bounds)) continue;
        bottom = MAX(bottom, CGRectGetMaxY(subview.frame));
        found = YES;
    }
    return found ? MIN(bottom, CGRectGetMaxY(row.bounds)) : CGRectGetMaxY(row.bounds);
}

// 玻璃圆盘比图标每边大 7pt（头像/音乐 4pt），行按右缘缩放后圆盘右缘会贴到屏幕边。
// 玻璃开启时把整栈往左移，保证圆盘右缘离屏幕边至少 8pt；按未平移的右缘计算，
// 避免已平移的 frame 让下次算出的量归零。玻璃关闭时返回 0，左移自动取消。
static CGFloat DKInteractionGlassShift(AWEElementStackView *stack) {
    if (!DKInteractionGlassEnabled()) return 0;
    CGFloat extent = MAX(kDKInteractionGlassPadding * DKInteractionScale(DKKeyInteractionScale),
                         MAX(kDKInteractionGlassRoundPadding * DKInteractionScale(DKKeyAvatarScale),
                             kDKInteractionGlassRoundPadding * DKInteractionScale(DKKeyMusicScale)));
    if (extent <= 0) return 0;
    CGFloat screenWidth = UIScreen.mainScreen.bounds.size.width;
    if (screenWidth <= 0) return 0;
    CGRect stackFrame = [stack convertRect:stack.bounds toView:nil];
    NSNumber *appliedNum = objc_getAssociatedObject(stack, &kDKInteractionGlassShiftKey);
    CGFloat applied = appliedNum ? appliedNum.doubleValue : 0;
    CGFloat naturalRight = CGRectGetMaxX(stackFrame) + applied;
    CGFloat slack = screenWidth - naturalRight;
    return MAX(0, extent - MAX(0, slack - 8.0));
}

void DKInteractionAppearanceApplyStack(AWEElementStackView *stack) {
    if (!DKInteractionIsRightStack(stack)) return;
    if (!gDKInteractionStacks) gDKInteractionStacks = [NSHashTable weakObjectsHashTable];
    [gDKInteractionStacks addObject:stack];

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEFeedVideoButton", buttons);
    for (UIView *button in buttons) {
        DKInteractionApplyButton((AWEFeedVideoButton *)button);
        if (@available(iOS 26.0, *)) DKInteractionApplyGlass((AWEFeedVideoButton *)button);
    }

    NSMutableArray<UIView *> *avatars = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", avatars);
    for (UIView *avatar in avatars) {
        DKInteractionApplyAvatar((AWEPlayInteractionUserProfileContainerView *)avatar, stack.bounds.size);
        if (@available(iOS 26.0, *)) DKInteractionApplyGlassAvatar((AWEPlayInteractionUserProfileContainerView *)avatar);
    }

    NSMutableArray<UIView *> *music = [NSMutableArray array];
    DKInteractionCollectMusic(stack, music);
    for (UIView *view in music) {
        DKInteractionApplyMusic(view, stack.bounds.size);
        if (@available(iOS 26.0, *)) DKInteractionApplyGlassMusic(view);
    }

    NSMutableArray<UIView *> *mutes = [NSMutableArray array];
    DKInteractionCollectMute(stack, mutes);
    for (UIView *view in mutes) DKInteractionApplyMute(view, stack.bounds.size);

    // 下载按钮行：跟随互动按钮的缩放与玻璃左移，插在分享行之后。
    DKInteractionDownloadButtonApplyStack(stack);

    // 每行按所含元素的比例贴右缘缩放，最底行以内容底边为锚，内容底边与进度条的间距保持 100% 时的值。
    DKAdjustStackRows(stack, DKStackEdgeRight,
                      ^CGFloat(UIView *row) { return DKInteractionRowScale(row); },
                      ^CGFloat(UIView *row) { return DKInteractionRowContentBottom(row); });
    // 上移整栈：栈的 bounds 随之上移，命中范围与显示一致；父视图不裁剪且高度覆盖上移范围。
    // 玻璃开启时同时左移，保证圆盘右缘离屏幕边至少 8pt（见 DKInteractionGlassShift）。
    CGFloat glassShift = DKInteractionGlassShift(stack);
    objc_setAssociatedObject(stack, &kDKInteractionGlassShiftKey, @(glassShift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKAdjustTransform(stack, CGAffineTransformMakeTranslation(-glassShift, -DKInteractionOffset(stack)));
}

#pragma mark - 移除

// 「移除」由 DKElementRowHiding 置 hidden 实现：隐藏行不参与命中，右侧栈按抖音原生排布收拢。
BOOL DKInteractionRowRemoved(UIView *row) {
    BOOL buttons = DKPrefDisplayMode(DKKeyInteractionDisplay) == DKDisplayModeRemove;
    BOOL avatar = DKPrefDisplayMode(DKKeyAvatarDisplay) == DKDisplayModeRemove;
    BOOL music = DKPrefDisplayMode(DKKeyMusicDisplay) == DKDisplayModeRemove;
    if (!buttons && !avatar && !music) return NO;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    UIView *stack = row.superview;
    if (!stackClass || ![stack isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)stack)) return NO;
    if (buttons && DKInteractionContainsClass(row, @"AWEFeedVideoButton")) return YES;
    if (avatar && DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    return music && DKInteractionContainsClass(row, @"AWEMusicCoverButton");
}

#pragma mark - 命中让位

// 进度条容器层级高于同父级的右侧栈，其扩展触控区会覆盖栈底部。
// 几何偏移生效时按 UIKit 兄弟顺序探测：仅当首个接收方为右侧栈且点落在可点目标自身 bounds 内时放手。
static BOOL DKInteractionStackClaimsPoint(UIView *container, CGPoint point, UIEvent *event) {
    if (!DKInteractionGeometryActive(container)) return NO;
    NSArray<UIView *> *siblings = container.superview.subviews;
    NSUInteger index = [siblings indexOfObjectIdenticalTo:container];
    if (!siblings || index == NSNotFound) return NO;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    while (index > 0) {
        UIView *sibling = siblings[--index];
        UIView *hit = [sibling hitTest:[sibling convertPoint:point fromView:container] withEvent:event];
        if (!hit) continue;
        if (![sibling isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)sibling)) return NO;
        NSMutableArray<UIView *> *targets = [NSMutableArray array];
        DKInteractionCollectClickTargets(sibling, targets);
        DKInteractionCollectMute(sibling, targets);
        for (UIView *target in targets) {
            if (![hit isDescendantOfView:target]) continue;
            return CGRectContainsPoint(target.bounds, [target convertPoint:point fromView:container]);
        }
        return NO;
    }
    return NO;
}

#pragma mark - 刷新与诊断

void DKInteractionAppearanceRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInteractionAppearanceRefresh(); });
        return;
    }
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

static NSString *DKInteractionDisplayText(DKDisplayMode value) {
    switch (value) {
        case DKDisplayModeHide: return @"隐藏";
        case DKDisplayModeRemove: return @"移除";
        default: return @"显示";
    }
}

NSString *DKInteractionAppearanceStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"互动按钮图标=%ld%% 数字=%ld%% 缩放=%ld%% 显示=%@\n",
        (long)DKInteractionStoredInteger(DKKeyInteractionIconAlpha, 100),
        (long)DKInteractionStoredInteger(DKKeyInteractionLabelAlpha, 100),
        (long)DKAdjustValue(DKKeyInteractionScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionDisplay))];
    [out appendFormat:@"头像透明度=%ld%% 缩放=%ld%% 显示=%@ · 听音乐透明度=%ld%% 缩放=%ld%% 显示=%@\n",
        (long)DKInteractionStoredInteger(DKKeyAvatarAlpha, 100),
        (long)DKAdjustValue(DKKeyAvatarScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyAvatarDisplay)),
        (long)DKInteractionStoredInteger(DKKeyMusicAlpha, 100),
        (long)DKAdjustValue(DKKeyMusicScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyMusicDisplay))];
    [out appendFormat:@"上移=%ldpt\n", (long)DKAdjustValue(DKKeyInteractionOffset)];
    [out appendFormat:@"液态玻璃=%@\n", DKPrefBool(DKKeyInteractionGlass)
        ? (DKPrefBool(DKKeyInteractionGlassClear) ? @"清透玻璃" : @"模糊玻璃") : @"关闭"];
    [out appendFormat:@"可见交互栈=%lu\n", (unsigned long)gDKInteractionStacks.allObjects.count];
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        NSMutableArray<UIView *> *music = [NSMutableArray array];
        DKInteractionCollectMusic(stack, music);
        [out appendFormat:@"  %@ frame=%@ 按钮=%lu 头像=%@ 音乐=%@\n",
            NSStringFromClass(stack.class), NSStringFromCGRect(stack.frame),
            (unsigned long)DKInteractionCountClass(stack, @"AWEFeedVideoButton"),
            DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView") ? @"有" : @"无",
            music.count ? NSStringFromClass(music.firstObject.class) : @"无"];
    }
    return out;
}

#pragma mark - Hook

%hook AWEDPlayerProgressContainerView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig(point, event);
    if (hit && DKInteractionStackClaimsPoint(self, point, event)) return nil;
    return hit;
}

%end

%ctor {
    %init;
}
