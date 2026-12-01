// DKInteractionDislikeButton.xm — 互动栏「不感兴趣」按钮：
// 点一下把当前视频标为不感兴趣（触发长按菜单里「不感兴趣」项的动作）。
// 动作来自长按菜单的数据：菜单打开时收录 identifier 为 dislike 的项，
// 按作品 itemID 存下它的 action；点按钮时按当前视频的 itemID 取出并触发。
// 没收录过（该视频没打开过长按菜单）时提示先长按一次。
//
// 0.7.14 修了两处：
//  (1) 点击无效：只钩旧面板 AWELongPressPanelTableViewController 的 setDataArray:
//      不够——新版抖音长按出来的是现代面板 AWEModernLongPressPanelTableViewController，
//      旧钩子根本收不到。所以两边都收：旧面板继续钩 setDataArray:，
//      现代面板钩 viewDidAppear:（这时 dataArray 肯定已设好），
//      旧面板也补一个 viewDidAppear: 兜底。
//      触发时优先走原生入口 [panel executeActionForViewModel:item]（行点击同款，
//      执行 action 并埋点），走不通才直接调 action 块。
//  (2) 拖动换位置：和下载按钮一样，长按拖动可左右移动（开关 + 偏移记忆）。

#import "DKInteractionDislikeButton.h"
#import "DouyinHeaders.h"
#import "DKInteractionAppearance.h"
#import "DKInteractionIconRules.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKPrompt.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 行高与原生按钮行一致（图标 44 + 间距 4 + 文字 16）。
static const CGFloat kDKDislikeRowHeight = 64.0;
static const CGFloat kDKDislikeIconSize = 44.0;
// 左右拖动范围（pt）：向左最多 60，向右最多 10，避免把按钮拖出屏幕。
static const CGFloat kDKDislikeDragMinX = -60.0;
static const CGFloat kDKDislikeDragMaxX = 10.0;

// 收录的「不感兴趣」动作：itemID -> @{ @"action": block, @"item": viewModel, @"panel": 面板控制器 }。
static NSMutableDictionary<NSString *, NSDictionary *> *gDKDislikeActions;

// 按钮文字与图标顶部约束：隐藏文字时把图标在行里居中。
static char kDKDislikeLabelKey;
static char kDKDislikeTopKey;
// 拖动用的关联对象键。
static char kDKDislikePanKey;
static char kDKDislikeDragStartKey;

// 拖动偏移（pt，正数向右），存在偏好里；默认 0。
static CGFloat DKDislikeOffsetX(void) {
    return (CGFloat)[NSUserDefaults.standardUserDefaults doubleForKey:DKKeyMediaSaveDislikeButtonOffsetX];
}
static void DKDislikeSetOffsetX(CGFloat offset) {
    [NSUserDefaults.standardUserDefaults setDouble:offset forKey:DKKeyMediaSaveDislikeButtonOffsetX];
}

// 前向声明：拖动手势里用到，定义在后面。
static void DKDislikeApplyOffset(UIButton *button, CGFloat offset);

#pragma mark - 收录长按菜单的「不感兴趣」动作

static void DKDislikeCaptureFromGroups(NSArray *groups, id panel) {
    if (![groups isKindOfClass:NSArray.class]) return;
    for (id group in groups) {
        id items = [group respondsToSelector:@selector(groupArr)] ? [group groupArr] : nil;
        if (![items isKindOfClass:NSArray.class]) continue;
        for (id item in (NSArray *)items) {
            if (![item respondsToSelector:@selector(panelBizVMIdentifier)]) continue;
            id identifier = [item panelBizVMIdentifier];
            if (![identifier isKindOfClass:NSString.class] || ![identifier isEqualToString:@"dislike"]) continue;
            id action = DKMediaValue(item, @"action");
            id aweme = DKMediaValue(item, @"awemeModel");
            id itemID = DKMediaValue(aweme, @"itemID");
            if (![itemID isKindOfClass:NSString.class] || ![itemID length]) continue;
            if (!action) continue;
            if (!gDKDislikeActions) gDKDislikeActions = [NSMutableDictionary dictionary];
            NSMutableDictionary *entry = [@{ @"action": action, @"item": item } mutableCopy];
            if (panel) entry[@"panel"] = panel;
            gDKDislikeActions[itemID] = entry;
        }
    }
}

// 旧面板：数据进来时收录。
%hook AWELongPressPanelTableViewController

- (void)setDataArray:(NSArray *)dataArray {
    DKDislikeCaptureFromGroups(dataArray, self);
    %orig(dataArray);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    DKDislikeCaptureFromGroups([self dataArray], self);
}

%end

// 现代面板：头文件里只有 dataArray 的 getter，没有 setDataArray: 的声明，
// 出现时再从 dataArray 里收录（这时数据肯定已设好）。
%hook AWEModernLongPressPanelTableViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    DKDislikeCaptureFromGroups([self dataArray], self);
}

%end

#pragma mark - 取当前作品

// 从视图沿响应链找播放控制器（Merge），取它的 model 的 itemID。
static NSString *DKDislikeItemIDForView(UIView *view) {
    Class mergeClass = NSClassFromString(@"AWEDPlayerViewController_Merge");
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if (mergeClass && [responder isKindOfClass:mergeClass]) {
            id model = DKMediaValue(responder, @"model");
            id itemID = DKMediaValue(model, @"itemID");
            if ([itemID isKindOfClass:NSString.class] && [itemID length]) return itemID;
            return nil;
        }
    }
    return nil;
}

#pragma mark - 按钮行

@interface DKDislikeButtonTarget : NSObject
- (void)dislikeButtonTapped:(UIButton *)sender;
- (void)dislikeButtonPanned:(UIPanGestureRecognizer *)pan;
@end

@implementation DKDislikeButtonTarget
- (void)dislikeButtonTapped:(UIButton *)sender {
    NSString *itemID = DKDislikeItemIDForView(sender);
    NSDictionary *entry = itemID ? gDKDislikeActions[itemID] : nil;
    id action = entry[@"action"];
    id item = entry[@"item"];
    id panel = entry[@"panel"];
    if (action) {
        // 优先走原生入口（和点菜单里那行同一条路：执行 action 并埋点）。
        if (panel && [panel respondsToSelector:@selector(executeActionForViewModel:)]) {
            @try {
                [panel executeActionForViewModel:item];
            } @catch (__unused NSException *e) {
                DKMediaSaveNote(@"[不感兴趣] 触发失败");
                return;
            }
            DKMediaSaveNote(@"[不感兴趣] 已标记");
            return;
        }
        // 面板不在了才直接调 action 块。签名不固定：带一个参数调（viewModel）最稳——
        // 不带参数的块多一个参数无害，带参数的块拿到 viewModel 正好。
        typedef void (^DKDislikeActionBlock)(id);
        @try {
            ((DKDislikeActionBlock)action)(item);
        } @catch (__unused NSException *e) {
            DKMediaSaveNote(@"[不感兴趣] 触发失败");
            return;
        }
        DKMediaSaveNote(@"[不感兴趣] 已标记");
        return;
    }
    DKMediaSaveNote(@"[不感兴趣] 请先长按视频打开菜单一次，再点此按钮");
}

// 左右拖动不感兴趣按钮：按钮和文字一起平移，松手就把偏移记下来，下次还在这。
// 拖动时手势会取消点击，所以拖完不会误触发；只点不拖时手势不认，点击正常。
- (void)dislikeButtonPanned:(UIPanGestureRecognizer *)pan {
    UIButton *button = (UIButton *)pan.view;
    if (!button) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(button, &kDKDislikeDragStartKey, @(DKDislikeOffsetX()),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *startNumber = objc_getAssociatedObject(button, &kDKDislikeDragStartKey);
    CGFloat start = startNumber ? startNumber.doubleValue : 0;
    CGPoint translation = [pan translationInView:button.superview];
    CGFloat offset = MAX(kDKDislikeDragMinX, MIN(kDKDislikeDragMaxX, start + translation.x));
    DKDislikeApplyOffset(button, offset);
    DKDislikeSetOffsetX(offset);
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled
        || pan.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(button, &kDKDislikeDragStartKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
@end

static DKDislikeButtonTarget *DKDislikeTarget(void) {
    static DKDislikeButtonTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [DKDislikeButtonTarget new]; });
    return target;
}

static UIView *DKDislikeRowInStack(AWEElementStackView *stack) {
    for (UIView *row in stack.arrangedSubviews) {
        if (row.tag == DKDislikeButtonRowTag) return row;
    }
    return nil;
}

static UIButton *DKDislikeButtonInRow(UIView *row) {
    for (UIView *subview in row.subviews) {
        if ([subview isKindOfClass:UIButton.class]) return (UIButton *)subview;
    }
    return nil;
}

static UILabel *DKDislikeLabelInRow(UIView *row) {
    for (UIView *subview in row.subviews) {
        if ([subview isKindOfClass:UILabel.class]) return (UILabel *)subview;
    }
    return nil;
}

// 按钮和「不感兴趣」文字一起左右平移 offset；玻璃圆盘是按钮的子视图，跟着按钮一起动。
static void DKDislikeApplyOffset(UIButton *button, CGFloat offset) {
    if (!button) return;
    button.transform = CGAffineTransformMakeTranslation(offset, 0);
    UILabel *label = DKDislikeLabelInRow(button.superview);
    if (label) label.transform = CGAffineTransformMakeTranslation(offset, 0);
}

// 开关开着时给不感兴趣按钮挂上拖动手势，关掉时摘掉；布局每次都调，开关随时生效。
static void DKDislikeUpdatePanGesture(UIButton *button) {
    if (!button) return;
    UIPanGestureRecognizer *pan = objc_getAssociatedObject(button, &kDKDislikePanKey);
    if (DKPrefBool(DKKeyMediaSaveDislikeButtonDraggable)) {
        if (!pan) {
            pan = [[UIPanGestureRecognizer alloc] initWithTarget:DKDislikeTarget()
                                                          action:@selector(dislikeButtonPanned:)];
            [button addGestureRecognizer:pan];
            objc_setAssociatedObject(button, &kDKDislikePanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (pan) {
        [button removeGestureRecognizer:pan];
        objc_setAssociatedObject(button, &kDKDislikePanKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKDislikeCollectButtons(UIView *root, NSMutableArray<UIButton *> *result) {
    if (!root) return;
    if ([root isKindOfClass:NSClassFromString(@"AWEFeedVideoButton")]) [result addObject:(UIButton *)root];
    for (UIView *subview in root.subviews) DKDislikeCollectButtons(subview, result);
}

// 分享行之后插入；找不到分享行时追加到末尾。
static void DKDislikeInsertRow(AWEElementStackView *stack, UIView *row) {
    NSUInteger at = stack.arrangedSubviews.count;
    for (NSUInteger i = 0; i < stack.arrangedSubviews.count; i++) {
        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
        DKDislikeCollectButtons(stack.arrangedSubviews[i], buttons);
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

static UIView *DKDislikeBuildRow(void) {
    UIView *row = [[UIView alloc] init];
    row.tag = DKDislikeButtonRowTag;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = @"不感兴趣";
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:32
                                                                                         weight:UIImageSymbolWeightRegular];
    UIImage *icon = [UIImage systemImageNamed:@"hand.thumbsdown" withConfiguration:config];
    [button setImage:icon forState:UIControlStateNormal];
    [button addTarget:DKDislikeTarget() action:@selector(dislikeButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:button];

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = @"不感兴趣";
    label.font = [UIFont systemFontOfSize:11];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    [row addSubview:label];

    NSLayoutConstraint *top = [button.topAnchor constraintEqualToAnchor:row.topAnchor];
    objc_setAssociatedObject(button, &kDKDislikeLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, &kDKDislikeTopKey, top, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:kDKDislikeRowHeight],
        top,
        [button.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
        [button.widthAnchor constraintEqualToConstant:kDKDislikeIconSize],
        [button.heightAnchor constraintEqualToConstant:kDKDislikeIconSize],
        [label.topAnchor constraintEqualToAnchor:button.bottomAnchor constant:4],
        [label.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
    ]];
    return row;
}

// 「不感兴趣」四字显隐：打开「隐藏不感兴趣文字」时只留图标，图标在行里居中。
static void DKDislikeApplyLabelVisibility(UIButton *button) {
    if (!button) return;
    UILabel *label = objc_getAssociatedObject(button, &kDKDislikeLabelKey);
    NSLayoutConstraint *top = objc_getAssociatedObject(button, &kDKDislikeTopKey);
    BOOL hide = DKPrefBool(DKKeyMediaSaveDislikeButtonHideLabel);
    if (label) label.hidden = hide;
    if (top) top.constant = hide ? (kDKDislikeRowHeight - kDKDislikeIconSize) / 2.0 : 0;
}

void DKInteractionDislikeButtonApplyStack(AWEElementStackView *stack) {
    if (!stack || !DKInteractionIsRightStack(stack)) return;
    UIView *row = DKDislikeRowInStack(stack);
    BOOL show = DKPrefBool(DKKeyMediaSaveDislikeButton)
        && DKPrefDisplayMode(DKKeyInteractionDisplay) != DKDisplayModeRemove;
    if (!show) {
        if (row) {
            [stack removeArrangedSubview:row];
            [row removeFromSuperview];
        }
        return;
    }
    if (!row) {
        row = DKDislikeBuildRow();
        DKDislikeInsertRow(stack, row);
    }
    UIButton *button = DKDislikeButtonInRow(row);
    if (button) {
        if (@available(iOS 26.0, *)) DKInteractionApplyGlassForCustomButton(button, button.imageView);
        DKDislikeApplyLabelVisibility(button);
        DKDislikeUpdatePanGesture(button);
        DKDislikeApplyOffset(button, DKDislikeOffsetX());
    }
}

%ctor {
    DKSettingsRegister(DKKeyMediaSaveDislikeButton, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDislikeButton, @"不感兴趣按钮",
                            @"在右侧互动按钮栏加一个「不感兴趣」按钮，点一下把当前视频标为不感兴趣。首次使用前需长按视频打开一次长按菜单（收录该视频的动作）。");
    });
    DKSettingsRegister(DKKeyMediaSaveDislikeButtonHideLabel, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDislikeButtonHideLabel, @"隐藏不感兴趣文字",
                            @"隐藏「不感兴趣」按钮下方的文字，只留图标；图标会在行里居中。");
    });
    DKSettingsRegister(DKKeyMediaSaveDislikeButtonDraggable, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDislikeButtonDraggable, @"拖动不感兴趣按钮",
                            @"打开后长按「不感兴趣」按钮可左右拖动换位置，松手自动记住，下次还在这。");
    });
}
