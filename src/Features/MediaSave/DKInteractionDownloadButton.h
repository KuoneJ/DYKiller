// DKInteractionDownloadButton.h — 互动栏下载按钮与点赞自动保存的布局入口。

#ifndef DKInteractionDownloadButton_h
#define DKInteractionDownloadButton_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

/// 下载按钮行的 tag：行缩放时按互动按钮的比例缩放。
static const NSInteger DKDownloadButtonRowTag = 7701;

/// 右侧互动栈布局后确保/移除下载按钮行并挂玻璃；不是右侧栈时直接返回。
/// 由 DKInteractionAppearanceApplyStack 调用。
void DKInteractionDownloadButtonApplyStack(AWEElementStackView *stack);

#endif /* DKInteractionDownloadButton_h */
