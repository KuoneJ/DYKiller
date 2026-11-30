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

// 图片框里的照片（最大的图）。图片框本身比照片大一圈，锚到它圆盘会成大气泡。
static UIImageView *DKInteractionLargestImageInView(UIView *root) {
    if (!root) return nil;
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKInteractionCollectViews(root, @"UIImageView", images);
    UIImageView *largest = nil;
    CGFloat largestArea = 0;
    for (UIImageView *image in images) {
        CGFloat area = CGRectGetWidth(image.bounds) * CGRectGetHeight(image.bounds);
        if (area > largestArea) { largestArea = area; largest = image; }
    }
    return largest;
}

static void DKInteractionApplyGlassAvatar(AWEPlayInteractionUserProfileContainerView *avatar) API_AVAILABLE(ios(26.0)) {
    if (!avatar) return;
    UIView *picture = DKInteractionAvatarPictureView(avatar);
    UIView *anchor = DKInteractionLargestImageInView(picture) ?: picture;
    if (!anchor) anchor = DKInteractionAvatarImage(avatar);
    // 圆盘比头像每边大的量可以自己调：默认 4pt，调小更贴头像，调大光晕更大。
    CGFloat padding = kDKInteractionGlassRoundPadding * DKInteractionScale(DKKeyInteractionAvatarGlassScale);
    DKInteractionApplyGlassDisc(avatar, anchor, avatar,
                                DKKeyAvatarDisplay, padding);
    DKInteractionApplyGlassFollow(avatar);
}

// 关注按钮本身改成液态：不是在加号后面加圆盘，而是把红色底清掉，按钮里垫一层玻璃，
// 白加号留在玻璃上面。红色可能在按钮底色、背景图、图里的红圆，也可能在小标本身或
// 一层圆底视图上，都清掉；原样只记一次，关玻璃时还原。
// 抖音会在小标自己的布局里重设红色底，所以除了整栈布局时跑一遍，还要在小标布局后补跑一次。
static char kDKInteractionFollowBackgroundColorKey;
static char kDKInteractionFollowBackgroundImageKey;
static char kDKInteractionFollowButtonImageKey;
static char kDKInteractionFollowHiddenViewsKey;
static char kDKInteractionFollowImageCheckKey;
static char kDKInteractionFollowImageResultKey;
static char kDKInteractionFollowRedBackgroundsKey;

// 颜色是不是不透明红。
static BOOL DKInteractionColorIsRed(UIColor *color) {
    if (!color) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
    return a > 0.5 && r > 0.6 && r > g + 0.2 && r > b + 0.2;
}

// 图片对角线 20% 处取样：红圆的边缘区是红色，加号只在中心；模板图取样为黑，不会误判。
static BOOL DKInteractionImageHasRed(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) return NO;
    size_t width = CGImageGetWidth(cgImage), height = CGImageGetHeight(cgImage);
    if (width < 4 || height < 4) return NO;
    size_t x = width / 5, y = height / 5;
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

// 同一张图只取样一次。
static BOOL DKInteractionImageViewHasRed(UIImageView *imageView) {
    UIImage *image = imageView.image;
    if (!image) return NO;
    id lastImage = objc_getAssociatedObject(imageView, &kDKInteractionFollowImageCheckKey);
    NSNumber *lastResult = objc_getAssociatedObject(imageView, &kDKInteractionFollowImageResultKey);
    if (lastImage == image && lastResult) return lastResult.boolValue;
    BOOL result = DKInteractionImageHasRed(image);
    objc_setAssociatedObject(imageView, &kDKInteractionFollowImageCheckKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(imageView, &kDKInteractionFollowImageResultKey, @(result), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

static UIImage *DKInteractionFollowPlusImage(void) {
    static UIImage *plus;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:12
                                                                                             weight:UIImageSymbolWeightSemibold];
        plus = [[UIImage systemImageNamed:@"plus" withConfiguration:config] imageWithTintColor:UIColor.whiteColor];
    });
    return plus;
}

// 关注小标视图。
static UIView *DKInteractionFollowPrompt(AWEPlayInteractionUserProfileContainerView *avatar) {
    NSMutableArray<UIView *> *prompts = [NSMutableArray array];
    DKInteractionCollectViews(avatar, @"AWEPlayInteractionFollowPromptView", prompts);
    return prompts.firstObject;
}

// 关注小标里的按钮；没有按钮时用小标视图本身。
static UIView *DKInteractionFollowTarget(UIView *prompt) {
    if (!prompt) return nil;
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(prompt, @"UIButton", buttons);
    UIView *largest = nil;
    CGFloat largestArea = 0;
    for (UIView *button in buttons) {
        CGFloat area = CGRectGetWidth(button.bounds) * CGRectGetHeight(button.bounds);
        if (area > largestArea) { largestArea = area; largest = button; }
    }
    return largest ?: prompt;
}

static void DKInteractionRestoreFollow(UIView *prompt) {
    if (!prompt) return;
    UIView *target = DKInteractionFollowTarget(prompt);
    if (target) {
        DKGlassFlexView *glass = objc_getAssociatedObject(target, &kDKInteractionGlassFollowKey);
        if (glass) [glass removeFromSuperview];
        objc_setAssociatedObject(target, &kDKInteractionGlassFollowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id color = objc_getAssociatedObject(target, &kDKInteractionFollowBackgroundColorKey);
        if (color) target.backgroundColor = (color == [NSNull null]) ? nil : (UIColor *)color;
        objc_setAssociatedObject(target, &kDKInteractionFollowBackgroundColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([target isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)target;
            id bgImage = objc_getAssociatedObject(target, &kDKInteractionFollowBackgroundImageKey);
            if (bgImage) [button setBackgroundImage:(bgImage == [NSNull null]) ? nil : (UIImage *)bgImage forState:UIControlStateNormal];
            objc_setAssociatedObject(target, &kDKInteractionFollowBackgroundImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            id image = objc_getAssociatedObject(target, &kDKInteractionFollowButtonImageKey);
            if (image) [button setImage:(image == [NSNull null]) ? nil : (UIImage *)image forState:UIControlStateNormal];
            objc_setAssociatedObject(target, &kDKInteractionFollowButtonImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSArray<UIView *> *hidden = objc_getAssociatedObject(target, &kDKInteractionFollowHiddenViewsKey);
        for (UIView *view in hidden) view.hidden = NO;
        objc_setAssociatedObject(target, &kDKInteractionFollowHiddenViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(target, &kDKInteractionGlassClearKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(target, &kDKInteractionGlassStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 小标子树里其它被清掉的红色底一起还原。
    NSMutableDictionary<NSValue *, UIColor *> *saved =
        objc_getAssociatedObject(prompt, &kDKInteractionFollowRedBackgroundsKey);
    if (saved) {
        for (NSValue *key in saved) {
            UIView *view = (UIView *)key.nonretainedObjectValue;
            if (view) view.backgroundColor = saved[key];
        }
        objc_setAssociatedObject(prompt, &kDKInteractionFollowRedBackgroundsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 对一个小标做关注按钮液态化。整栈布局和小标自己布局后都会跑，幂等。
static void DKInteractionApplyGlassFollowPrompt(UIView *prompt) API_AVAILABLE(ios(26.0)) {
    if (!prompt) return;
    UIView *target = DKInteractionFollowTarget(prompt);
    if (!target) return;
    if (!DKInteractionGlassEnabled()
        || DKPrefDisplayMode(DKKeyAvatarDisplay) != DKDisplayModeShow) {
        DKInteractionRestoreFollow(prompt);
        return;
    }
    if (CGRectGetWidth(target.bounds) < 8.0 || CGRectGetHeight(target.bounds) < 8.0) return;
    // 记原样（只记一次）。
    if (!objc_getAssociatedObject(target, &kDKInteractionFollowBackgroundColorKey)) {
        objc_setAssociatedObject(target, &kDKInteractionFollowBackgroundColorKey,
                                 target.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    target.backgroundColor = UIColor.clearColor;
    UIButton *button = [target isKindOfClass:UIButton.class] ? (UIButton *)target : nil;
    if (button) {
        if (!objc_getAssociatedObject(target, &kDKInteractionFollowBackgroundImageKey)) {
            UIImage *bg = [button backgroundImageForState:UIControlStateNormal];
            objc_setAssociatedObject(target, &kDKInteractionFollowBackgroundImageKey,
                                     bg ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [button setBackgroundImage:nil forState:UIControlStateNormal];
        // 按钮本身的图带红圆时换成白加号。
        if (button.imageView.image && DKInteractionImageViewHasRed(button.imageView)) {
            if (!objc_getAssociatedObject(target, &kDKInteractionFollowButtonImageKey)) {
                objc_setAssociatedObject(target, &kDKInteractionFollowButtonImageKey,
                                         button.imageView.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [button setImage:DKInteractionFollowPlusImage() forState:UIControlStateNormal];
        }
    }
    // 小标子树里其它带红色底的视图也清掉（跳过目标本身，它的原样上面已记；原样只记第一次）。
    NSMutableDictionary<NSValue *, UIColor *> *saved =
        objc_getAssociatedObject(prompt, &kDKInteractionFollowRedBackgroundsKey);
    if (!saved) {
        saved = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(prompt, &kDKInteractionFollowRedBackgroundsKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    DKInteractionCollectViews(prompt, @"UIView", views);
    for (UIView *view in views) {
        if (view == target) continue;
        if (!DKInteractionColorIsRed(view.backgroundColor)) continue;
        NSValue *key = [NSValue valueWithNonretainedObject:view];
        if (!saved[key]) saved[key] = view.backgroundColor;
        view.backgroundColor = UIColor.clearColor;
    }
    // 其余带红圆的图片视图藏掉（按钮本身的图已在上面处理，不重复藏）；不再红的放出来。
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKInteractionCollectViews(target, @"UIImageView", images);
    NSMutableArray<UIView *> *hidden = [NSMutableArray array];
    for (UIImageView *imageView in images) {
        if (button && imageView == button.imageView) continue;
        if (DKInteractionImageViewHasRed(imageView)) {
            imageView.hidden = YES;
            [hidden addObject:imageView];
        }
    }
    NSArray<UIView *> *previouslyHidden = objc_getAssociatedObject(target, &kDKInteractionFollowHiddenViewsKey);
    for (UIView *view in previouslyHidden) if (![hidden containsObject:view]) view.hidden = NO;
    objc_setAssociatedObject(target, &kDKInteractionFollowHiddenViewsKey, [hidden copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 玻璃垫在目标里最底层，加号在上面；玻璃不参与触摸，点按仍落在按钮上。
    DKGlassFlexView *glass = objc_getAssociatedObject(target, &kDKInteractionGlassFollowKey);
    if (!glass) {
        glass = [[DKGlassFlexView alloc] initWithEffect:nil];
        glass.userInteractionEnabled = NO;
        glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        glass.flexSourceView = target;
        objc_setAssociatedObject(target, &kDKInteractionGlassFollowKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(glass.frame, target.bounds)) glass.frame = target.bounds;
    if (glass.superview != target || [target.subviews indexOfObject:glass] != 0) {
        [target insertSubview:glass atIndex:0];
    }
    BOOL clear = DKInteractionGlassUsesClear();
    NSNumber *appliedClear = objc_getAssociatedObject(target, &kDKInteractionGlassClearKey);
    NSNumber *appliedStyle = objc_getAssociatedObject(target, &kDKInteractionGlassStyleKey);
    if (!glass.effect || !appliedClear || appliedClear.boolValue != clear
        || !appliedStyle || appliedStyle.integerValue != UIUserInterfaceStyleLight) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
            clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
        effect.tintColor = clear ? [UIColor colorWithWhite:1.0 alpha:0.25] : nil;
        effect.interactive = YES;
        glass.effect = effect;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        objc_setAssociatedObject(target, &kDKInteractionGlassClearKey, @(clear),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(target, &kDKInteractionGlassStyleKey, @(UIUserInterfaceStyleLight),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInteractionApplyGlassFollow(AWEPlayInteractionUserProfileContainerView *avatar) API_AVAILABLE(ios(26.0)) {
    if (!avatar) return;
    DKInteractionApplyGlassFollowPrompt(DKInteractionFollowPrompt(avatar));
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
                         MAX(kDKInteractionGlassRoundPadding * DKInteractionScale(DKKeyInteractionAvatarGlassScale)
                                 * DKInteractionScale(DKKeyAvatarScale),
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

// 关注小标：抖音会在它自己的布局里重设红色底，整栈布局跑完之后还可能再盖回来，
// 所以在小标布局后也补跑一次关注按钮液态化（幂等）。
%hook AWEPlayInteractionFollowPromptView

- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKInteractionApplyGlassFollowPrompt(self);
}

%end

%ctor {
    %init;
}
