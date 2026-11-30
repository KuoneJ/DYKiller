// DKLikeAutoSave.xm — 点赞自动保存：原生点赞（点按钮 / 双击）把视频标为已赞后，自动保存该视频。
// 检测用 KVO 观察当前作品模型的 digged：NO -> YES 翻转时触发一次保存。
// 之前钩 sendAction 的做法没生效（抖音点赞不走 UIControl 的 sendAction），所以改成观察模型。

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKMediaSaveTask.h"
#import "DKMediaSelect.h"
#import "DKPrompt.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 本 session 已自动保存过的 itemID，避免重复保存。
static NSMutableSet<NSString *> *gDKLikeAutoSavedIDs;

// 当前正在观察的模型（弱引用）与观察者。
static __weak id gDKLikeObservedModel;
static NSObject *gDKLikeObserver;

@interface DKLikeAutoSaveObserver : NSObject
@end

@implementation DKLikeAutoSaveObserver
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (![keyPath isEqualToString:@"digged"]) return;
    if (!DKPrefBool(DKKeyMediaSaveLikeAutoSave)) return;
    id oldValue = change[NSKeyValueChangeOldKey];
    id newValue = change[NSKeyValueChangeNewKey];
    BOOL wasLiked = [oldValue respondsToSelector:@selector(boolValue)] && [oldValue boolValue];
    BOOL nowLiked = [newValue respondsToSelector:@selector(boolValue)] && [newValue boolValue];
    // 只有 NO -> YES 的翻转才保存（已赞的视频切回来时不重复保存）。
    if (wasLiked || !nowLiked) return;
    NSString *itemID = [DKMediaValue(object, @"itemID") isKindOfClass:NSString.class]
        ? DKMediaValue(object, @"itemID") : nil;
    if (!itemID.length) return;
    if (!gDKLikeAutoSavedIDs) gDKLikeAutoSavedIDs = [NSMutableSet set];
    if ([gDKLikeAutoSavedIDs containsObject:itemID]) return;
    [gDKLikeAutoSavedIDs addObject:itemID];
    NSDictionary *dict = DKResolveAweme(object);
    NSArray<DKMediaSaveItem *> *items;
    if (DKSelectAwemeIsAlbum(dict)) items = DKSelectAlbumItems(dict, NO);
    else {
        DKMediaSaveItem *item = DKSelectAwemeMain(dict);
        items = item ? @[item] : @[];
    }
    if (!items.count) return;
    DKMediaSaveRun(items, @"点赞自动保存", DKPromptSceneForResponder(nil));
}
@end

// 切换到新作品时重新观察它的 digged；同一模型不重复观察。
static void DKLikeAutoSaveObserveModel(id model) {
    if (!model || model == gDKLikeObservedModel) return;
    if (gDKLikeObservedModel && gDKLikeObserver) {
        @try { [gDKLikeObservedModel removeObserver:gDKLikeObserver forKeyPath:@"digged"]; } @catch (__unused NSException *e) {}
    }
    gDKLikeObservedModel = model;
    if (!gDKLikeObserver) gDKLikeObserver = [DKLikeAutoSaveObserver new];
    @try { [model addObserver:gDKLikeObserver forKeyPath:@"digged" options:NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew context:NULL]; } @catch (__unused NSException *e) {}
}

// 从任一视图沿响应链找播放控制器，取当前作品模型并观察它。
// 由互动栈布局时调用（新视频出现会重新布局）。
void DKLikeAutoSaveTrackView(UIView *view) {
    if (!DKPrefBool(DKKeyMediaSaveLikeAutoSave)) return;
    Class mergeClass = NSClassFromString(@"AWEDPlayerViewController_Merge");
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if (mergeClass && [responder isKindOfClass:mergeClass]) {
            DKLikeAutoSaveObserveModel(DKMediaValue(responder, @"model"));
            return;
        }
    }
}

%ctor {
    DKSettingsRegister(DKKeyMediaSaveLikeAutoSave, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveLikeAutoSave, @"点赞自动保存",
                            @"点赞（点按钮或双击）后自动保存当前视频：视频存无水印主源，图文存当前图。只在没赞变已赞时保存一次，已赞过的视频不再重复保存。");
    });
}
