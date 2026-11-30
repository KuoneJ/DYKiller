// DKInteractionDislikeButton.xm — 互动栏「不感兴趣」按钮：
// 点一下把当前视频标为不感兴趣（触发长按菜单里「不感兴趣」项的动作）。
// 动作来自长按菜单的数据：菜单打开时收录 identifier 为 dislike 的项，
// 按作品 itemID 存下它的 action；点按钮时按当前视频的 itemID 取出并触发。
// 没收录过（该视频没打开过长按菜单）时提示先长按一次。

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

// 收录的「不感兴趣」动作：itemID -> @{ @"action": block, @"item": viewModel }。
static NSMutableDictionary<NSString *, NSDictionary *> *gDKDislikeActions;

// 按钮文字与图标顶部约束：隐藏文字时把图标在行里居中。
static char kDKDislikeLabelKey;
static char kDKDislikeTopKey;

#pragma mark - 收录长按菜单的「不感兴趣」动作

static void DKDislikeCaptureFromGroups(NSArray *groups) {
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
            gDKDislikeActions[itemID] = @{ @"action": action, @"item": item };
        }
    }
}

%hook AWELongPressPanelTableViewController

- (void)setDataArray:(NSArray *)dataArray {
    DKDislikeCaptureFromGroups(dataArray);
    %orig(dataArray);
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
@end

@implementation DKDislikeButtonTarget
- (void)dislikeButtonTapped:(UIButton *)sender {
    NSString *itemID = DKDislikeItemIDForView(sender);
    NSDictionary *entry = itemID ? gDKDislikeActions[itemID] : nil;
    id action = entry[@"action"];
    id item = entry[@"item"];
    if (action) {
        // 动作块签名不固定：带一个参数调（viewModel）最稳——
        // 不带参数的块多一个参数无害，带参数的块拿到 viewModel 正好。
        typedef void (^DKDislikeActionBlock)(id);
        @try {
            ((DKDislikeActionBlock)action)(item);
        } @catch (__unused NSException *e) {
            DKMediaSaveNote(@"[不感兴趣] 触发失败");
        }
        DKMediaSaveNote(@"[不感兴趣] 已标记");
        return;
    }
    DKMediaSaveNote(@"[不感兴趣] 请先长按视频打开菜单一次，再点此按钮");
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
}
