// DKInteractionDownloadButton.xm — 互动栏下载按钮与点赞自动保存：按钮插在分享行之后，
// 点一下保存当前作品（视频存无水印主源，图文存当前图）；点赞翻成已赞时自动保存一次。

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
// 自动保存去重：同作品只自动保存一次，会话内有效。
static NSMutableSet<NSString *> *gDKDownloadAutoSavedIDs;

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

#pragma mark - 下载按钮行

@interface DKDownloadButtonTarget : NSObject
- (void)downloadButtonTapped:(UIButton *)sender;
@end

@implementation DKDownloadButtonTarget
- (void)downloadButtonTapped:(UIButton *)sender {
    DKMediaSaveHit(DKMediaSaveEntryDownloadButton);
    DKDownloadSaveAweme(DKDownloadAwemeForView(sender), sender, @"互动栏·下载按钮");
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

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:kDKDownloadRowHeight],
        [button.topAnchor constraintEqualToAnchor:row.topAnchor],
        [button.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
        [button.widthAnchor constraintEqualToConstant:kDKDownloadIconSize],
        [button.heightAnchor constraintEqualToConstant:kDKDownloadIconSize],
        [label.topAnchor constraintEqualToAnchor:button.bottomAnchor constant:4],
        [label.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
    ]];
    return row;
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
    if (@available(iOS 26.0, *)) {
        UIButton *button = DKDownloadButtonInRow(row);
        if (button) DKInteractionApplyGlassForCustomButton(button, button.imageView);
    }
}

#pragma mark - 点赞自动保存

// 已赞判定：模型 digged 优先，取不到时看爱心图标是不是已赞态。
static BOOL DKDownloadLiked(id aweme, AWEFeedVideoButton *button) {
    id digged = DKMediaValue(aweme, @"digged");
    if ([digged respondsToSelector:@selector(boolValue)] && [digged boolValue]) return YES;
    if (button) {
        DKInteractionIconSlot slot = DKInteractionIconSlotForName(DKMediaValue(button, @"imageNameString"));
        if (slot == DKInteractionIconLikeAfter) return YES;
    }
    return NO;
}

// 点赞动作前记下已赞态，0.3 秒后复查：只有从未赞翻成已赞才保存；用点赞那一刻的作品，
// 避免 0.3 秒内滑到下一个视频时把新视频误存；同作品会话内只自动保存一次。
static void DKDownloadWatchLike(UIView *view, AWEFeedVideoButton *button) {
    if (!DKPrefBool(DKKeyMediaSaveLikeAutoSave)) return;
    id aweme = DKDownloadAwemeForView(view);
    if (!aweme) return;
    BOOL likedBefore = DKDownloadLiked(aweme, button);
    __weak UIView *weakView = view;
    __weak AWEFeedVideoButton *weakButton = button;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongView = weakView;
        if (!strongView || !strongView.window || likedBefore) return;
        if (!DKDownloadLiked(aweme, weakButton)) return;
        NSString *itemID = DKMediaValue(aweme, @"itemID");
        if ([itemID isKindOfClass:NSString.class] && itemID.length) {
            if (!gDKDownloadAutoSavedIDs) gDKDownloadAutoSavedIDs = [NSMutableSet set];
            if ([gDKDownloadAutoSavedIDs containsObject:itemID]) return;
            if (gDKDownloadAutoSavedIDs.count > 200) [gDKDownloadAutoSavedIDs removeAllObjects];
            [gDKDownloadAutoSavedIDs addObject:itemID];
        }
        DKMediaSaveHit(DKMediaSaveEntryLikeAutoSave);
        DKDownloadSaveAweme(aweme, strongView, @"点赞自动保存");
    });
}

%group DKDownloadLikeButtonHooks
%hook AWEFeedVideoButton
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    BOOL like = NO;
    if (DKPrefBool(DKKeyMediaSaveLikeAutoSave)) {
        DKInteractionIconSlot slot = DKInteractionIconSlotForName(DKMediaValue(self, @"imageNameString"));
        like = (slot == DKInteractionIconLikeBefore || slot == DKInteractionIconLikeAfter)
            && DKPlayInteractionControllerForView(self) != nil;
    }
    if (like) DKDownloadWatchLike(self, self);
    %orig;
}
%end
%end

%group DKDownloadDoubleTapHooks
%hook AWEPlayInteractionViewController
- (void)onPlayer:(id)player didDoubleClick:(id)event {
    if (DKPrefBool(DKKeyMediaSaveLikeAutoSave)) DKDownloadWatchLike(self.view, nil);
    %orig;
}
%end
%end

%ctor {
    DKSettingsRegister(DKKeyMediaSaveDownloadButton, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveDownloadButton, @"下载按钮",
                            @"在右侧互动按钮栏（分享按钮下方）加一个下载按钮，点一下保存当前作品：视频存无水印主源，图文存当前图。");
    });
    DKSettingsRegister(DKKeyMediaSaveLikeAutoSave, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveLikeAutoSave, @"点赞自动保存",
                            @"点赞（点爱心或双击视频）后自动保存当前视频，同作品只自动保存一次；取消点赞不保存。");
    });

    Class button = NSClassFromString(@"AWEFeedVideoButton");
    BOOL likeInstalled = DKMediaMethod(button, @selector(sendAction:to:forEvent:), "v:@@");
    if (likeInstalled) %init(DKDownloadLikeButtonHooks);
    Class interaction = NSClassFromString(@"AWEPlayInteractionViewController");
    BOOL tapInstalled = DKMediaMethod(interaction, @selector(onPlayer:didDoubleClick:), "v@@");
    if (tapInstalled) %init(DKDownloadDoubleTapHooks);
    DKMediaSaveInstalled(DKMediaSaveEntryLikeAutoSave, likeInstalled || tapInstalled);
    // 下载按钮行由 DKInteractionAppearanceApplyStack 直接调用，随编译进包，无需方法挂钩。
    DKMediaSaveInstalled(DKMediaSaveEntryDownloadButton, YES);
}
