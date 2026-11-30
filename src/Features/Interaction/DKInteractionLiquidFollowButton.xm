// DKInteractionLiquidFollowButton.xm — 单独的液态关注按钮：
// 椭圆形液态玻璃按钮，中间白色「+」；点一下关注当前视频作者（触发原生关注按钮的动作，原生按钮外观不动）。
// 长按（0.4 秒）后可上下左右拖动，位置相对头像保存，换视频后仍在同一处；圆角在设置里调（0 = 直角，18 = 全圆 pill）。

#import "DKInteractionLiquidFollowButton.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKGlassFlexView.h"
#import "DKInteractionAppearance.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 按钮尺寸：椭圆 pill，宽 64 高 36。
static const CGFloat kDKLiquidFollowWidth = 64.0;
static const CGFloat kDKLiquidFollowHeight = 36.0;
// 默认相对头像中心的位置：头像左侧偏下，不遮原生关注。
static const CGFloat kDKLiquidFollowDefaultOffsetX = -74.0;
static const CGFloat kDKLiquidFollowDefaultOffsetY = 34.0;

// 按钮位置相对头像中心的偏移（NSUserDefaults double，默认见下）。
static CGFloat DKLiquidFollowOffsetX(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return [defaults objectForKey:DKKeyInteractionLiquidFollowOffsetX]
        ? (CGFloat)[defaults doubleForKey:DKKeyInteractionLiquidFollowOffsetX]
        : kDKLiquidFollowDefaultOffsetX;
}
static CGFloat DKLiquidFollowOffsetY(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return [defaults objectForKey:DKKeyInteractionLiquidFollowOffsetY]
        ? (CGFloat)[defaults doubleForKey:DKKeyInteractionLiquidFollowOffsetY]
        : kDKLiquidFollowDefaultOffsetY;
}
static void DKLiquidFollowSetOffset(CGFloat x, CGFloat y) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setDouble:x forKey:DKKeyInteractionLiquidFollowOffsetX];
    [defaults setDouble:y forKey:DKKeyInteractionLiquidFollowOffsetY];
}

// 按钮与拖拽状态。
static char kDKLiquidFollowButtonKey;
static char kDKLiquidFollowDragStartKey;   // NSValue(CGPoint) 拖拽起始触点（按钮父视图坐标）
static char kDKLiquidFollowDragBaseKey;    // NSValue(CGPoint) 拖拽起始偏移
static char kDKLiquidFollowGlassKey;
static char kDKLiquidFollowDragStartKey;   // NSValue(CGPoint) 拖拽起始触点（按钮父视图坐标）
static char kDKLiquidFollowDragBaseKey;    // NSValue(CGPoint) 拖拽起始偏移
static char kDKLiquidFollowGlassKey;

#pragma mark - 触发原生关注

// 找头像容器里的关注提示视图（AWEPlayInteractionFollowPromptView），
// 对里面的按钮逐个触发其注册的 target-action；没注册时直接 sendAction。
static BOOL DKLiquidFollowTriggerNative(UIView *stack) {
    __block BOOL triggered = NO;
    NSMutableArray<UIView *> *containers = [NSMutableArray array];
    // 在栈里找头像容器。
    __block void (^collect)(UIView *);
    collect = ^(UIView *root) {
        if (!root) return;
        if ([root isKindOfClass:NSClassFromString(@"AWEPlayInteractionUserProfileContainerView")]) [containers addObject:root];
        for (UIView *subview in root.subviews) collect(subview);
    };
    collect(stack);
    for (UIView *container in containers) {
        NSMutableArray<UIView *> *prompts = [NSMutableArray array];
        __block void (^collectPrompt)(UIView *);
        collectPrompt = ^(UIView *root) {
            if (!root) return;
            if ([root isKindOfClass:NSClassFromString(@"AWEPlayInteractionFollowPromptView")]) [prompts addObject:root];
            for (UIView *subview in root.subviews) collectPrompt(subview);
        };
        collectPrompt(container);
        for (UIView *prompt in prompts) {
            NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
            __block void (^collectButton)(UIView *);
            collectButton = ^(UIView *root) {
                if (!root) return;
                if ([root isKindOfClass:UIButton.class]) [buttons addObject:(UIButton *)root];
                for (UIView *subview in root.subviews) collectButton(subview);
            };
            collectButton(prompt);
            for (UIButton *button in buttons) {
                NSSet *events = button.allControlEvents;
                for (NSNumber *eventNumber in events) {
                    UIControlEvents event = (UIControlEvents)eventNumber.unsignedIntegerValue;
                    if (!event) continue;
                    for (id target in [button actionsForTarget:nil forControlEvent:event] ?: @[]) {
                        (void)target;
                    }
                    NSArray *targets = [button allTargets].allObjects;
                    for (id target in targets) {
                        NSArray *actions = [button actionsForTarget:target forControlEvent:event];
                        for (NSString *action in actions ?: @[]) {
                            SEL sel = NSSelectorFromString(action);
                            if ([target respondsToSelector:sel]) {
                                @try {
                                    [button sendAction:sel to:target forEvent:nil];
                                    triggered = YES;
                                } @catch (__unused NSException *e) {}
                            }
                        }
                    }
                }
                if (!triggered) {
                    // 没注册 target-action 时直接发 TouchUpInside。
                    @try {
                        [button sendActionsForControlEvents:UIControlEventTouchUpInside];
                        triggered = YES;
                    } @catch (__unused NSException *e) {}
                }
            }
        }
    }
    return triggered;
}

#pragma mark - 按钮

// 前置声明：按钮位置刷新函数在 DKLiquidFollowTarget 的实现里被调用，定义在后。
static void DKInteractionLiquidFollowButtonRefreshPosition(UIButton *button);

@interface DKLiquidFollowTarget : NSObject
- (void)liquidFollowTapped:(UIButton *)sender;
- (void)liquidFollowLongPressed:(UILongPressGestureRecognizer *)gesture;
@end

@implementation DKLiquidFollowTarget
- (void)liquidFollowTapped:(UIButton *)sender {
    // 找到栈：按钮的父视图即栈的父视图，栈是它的子视图之一。
    UIView *container = sender.superview;
    AWEElementStackView *stack = nil;
    for (UIView *subview in container.subviews) {
        if ([subview isKindOfClass:NSClassFromString(@"AWEElementStackView")] && DKInteractionIsRightStack((AWEElementStackView *)subview)) {
            stack = (AWEElementStackView *)subview;
            break;
        }
    }
    if (stack && DKInteractionIsRightStack(stack)) {
        if (DKLiquidFollowTriggerNative(stack)) {
            DKMediaSaveNote(@"[关注] 已关注");
            return;
        }
    }
    DKMediaSaveNote(@"[关注] 未找到原生关注按钮");
}

// 长按后拖动：Began 记起始点，Changed 按触点移动并实时存偏移，Ended 结束。
- (void)liquidFollowLongPressed:(UILongPressGestureRecognizer *)gesture {
    UIButton *button = (UIButton *)gesture.view;
    UIView *container = button.superview;
    if (!container) return;
    CGPoint location = [gesture locationInView:container];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(button, &kDKLiquidFollowDragStartKey, [NSValue valueWithCGPoint:location], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGFloat baseX = DKLiquidFollowOffsetX();
        CGFloat baseY = DKLiquidFollowOffsetY();
        objc_setAssociatedObject(button, &kDKLiquidFollowDragBaseKey, [NSValue valueWithCGPoint:CGPointMake(baseX, baseY)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        NSValue *startValue = objc_getAssociatedObject(button, &kDKLiquidFollowDragStartKey);
        NSValue *baseValue = objc_getAssociatedObject(button, &kDKLiquidFollowDragBaseKey);
        if (!startValue || !baseValue) return;
        CGPoint start = startValue.CGPointValue;
        CGPoint base = baseValue.CGPointValue;
        CGFloat offsetX = base.x + (location.x - start.x);
        CGFloat offsetY = base.y + (location.y - start.y);
        // 限制在屏幕内大致范围（相对头像中心，左右上下各不超过 200pt）。
        offsetX = fmax(-200, fmin(200, offsetX));
        offsetY = fmax(-200, fmin(200, offsetY));
        DKLiquidFollowSetOffset(offsetX, offsetY);
        DKInteractionLiquidFollowButtonRefreshPosition(button);
    }
}
@end

static DKLiquidFollowTarget *DKLiquidFollowTargetInstance(void) {
    static DKLiquidFollowTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [DKLiquidFollowTarget new]; });
    return target;
}

// 按当前偏移把按钮摆到头像中心附近（相对头像中心 + 偏移）。
static void DKInteractionLiquidFollowButtonRefreshPosition(UIButton *button) {
    UIView *container = button.superview;
    if (!container) return;
    // 头像中心（容器坐标）：在栈里找头像容器行的中心。
    CGPoint avatarCenter = CGPointMake(CGRectGetWidth(container.bounds) - 32, 120);
    for (UIView *subview in container.subviews) {
        if (![subview isKindOfClass:NSClassFromString(@"AWEElementStackView")]) continue;
        AWEElementStackView *stack = (AWEElementStackView *)subview;
        if (!DKInteractionIsRightStack(stack)) continue;
        for (UIView *row in stack.arrangedSubviews) {
            __block BOOL isAvatar = NO;
            __block void (^check)(UIView *);
            check = ^(UIView *root) {
                if (!root || isAvatar) return;
                if ([root isKindOfClass:NSClassFromString(@"AWEPlayInteractionUserProfileContainerView")]) isAvatar = YES;
                for (UIView *s in root.subviews) check(s);
            };
            check(row);
            if (isAvatar) {
                CGPoint centerInContainer = [row.superview convertPoint:row.center toView:container];
                avatarCenter = centerInContainer;
                break;
            }
        }
    }
    CGFloat offsetX = DKLiquidFollowOffsetX();
    CGFloat offsetY = DKLiquidFollowOffsetY();
    button.center = CGPointMake(avatarCenter.x + offsetX, avatarCenter.y + offsetY);
}

static UIButton *DKLiquidFollowBuildButton(void) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, kDKLiquidFollowWidth, kDKLiquidFollowHeight);
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = @"关注";
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:20
                                                                                         weight:UIImageSymbolWeightSemibold];
    UIImage *plus = [UIImage systemImageNamed:@"plus" withConfiguration:config];
    [button setImage:plus forState:UIControlStateNormal];
    [button addTarget:DKLiquidFollowTargetInstance() action:@selector(liquidFollowTapped:) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:DKLiquidFollowTargetInstance()
                                                                                             action:@selector(liquidFollowLongPressed:)];
    longPress.minimumPressDuration = 0.4;
    longPress.allowableMovement = 1000;
    [button addGestureRecognizer:longPress];
    return button;
}

// 圆角：设置里的值（0–18，登记在 DKAdjustRange），默认 18（全圆 pill）。
static void DKLiquidFollowApplyCornerRadius(UIButton *button) {
    CGFloat radius = (CGFloat)DKAdjustValue(DKKeyInteractionLiquidFollowCornerRadius);
    radius = fmax(0, fmin(kDKLiquidFollowHeight / 2.0, radius));
    button.layer.cornerRadius = radius;
    button.clipsToBounds = YES;
}

void DKInteractionLiquidFollowButtonApplyStack(AWEElementStackView *stack) {
    if (!stack || !DKInteractionIsRightStack(stack)) return;
    UIView *container = stack.superview;
    if (!container) return;
    UIButton *button = objc_getAssociatedObject(container, &kDKLiquidFollowButtonKey);
    BOOL show = DKPrefBool(DKKeyInteractionLiquidFollow);
    if (!show) {
        if (button) [button removeFromSuperview];
        return;
    }
    if (!button || button.superview != container) {
        if (button) [button removeFromSuperview];
        button = DKLiquidFollowBuildButton();
        objc_setAssociatedObject(container, &kDKLiquidFollowButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [container addSubview:button];
        // 玻璃：用互动玻璃的通用做法，在按钮上挂一层液态玻璃。
        if (@available(iOS 26.0, *)) {
            DKGlassFlexView *glass = [[DKGlassFlexView alloc] init];
            glass.userInteractionEnabled = NO;
            glass.translatesAutoresizingMaskIntoConstraints = NO;
            [button insertSubview:glass atIndex:0];
            [NSLayoutConstraint activateConstraints:@[
                [glass.topAnchor constraintEqualToAnchor:button.topAnchor],
                [glass.bottomAnchor constraintEqualToAnchor:button.bottomAnchor],
                [glass.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
                [glass.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
            ]];
            objc_setAssociatedObject(button, &kDKLiquidFollowGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    DKLiquidFollowApplyCornerRadius(button);
    DKInteractionLiquidFollowButtonRefreshPosition(button);
}

%ctor {
    DKSettingsRegister(DKKeyInteractionLiquidFollow, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyInteractionLiquidFollow, @"液态关注按钮",
                            @"在视频右侧加一个单独的液态关注按钮（椭圆形，中间白色加号），点一下关注当前作者；原生关注按钮不动。长按按钮可上下左右拖动位置。");
    });
    DKSettingsRegister(DKKeyInteractionLiquidFollowCornerRadius, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAdjustSlider(DKKeyInteractionLiquidFollowCornerRadius, @"液态关注圆角",
                                                       @"圆角：0 为直角，18 为全圆（椭圆形）。", ^(__unused NSInteger value) {
            DKInteractionAppearanceRefresh();
        });
        return DKSettingsWithInfo(item, @"液态关注按钮的圆角半径，0–18 pt，默认 18（椭圆形）。");
    });
}
