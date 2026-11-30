// DKLikeAutoSave.h — 点赞自动保存：观察当前作品模型的 digged 翻转，触发一次保存。

#ifndef DKLikeAutoSave_h
#define DKLikeAutoSave_h

#import <UIKit/UIKit.h>

/// 从任一视图沿响应链找播放控制器，观察当前作品模型的 digged。
/// 由互动栈布局时调用（新视频出现会重新布局）。
void DKLikeAutoSaveTrackView(UIView *view);

#endif /* DKLikeAutoSave_h */
