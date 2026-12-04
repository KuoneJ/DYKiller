// DKPlaybackHideExtras.xm — 播放页多余元素隐藏：
// 暂停时出现的视频播放进度条（AWEFeedProgressSlider，含拖动寻址条），
// 图文作品底部的图片翻页指示器（AWEStoryProgressContainerView，分段条 / 圆点）。
// 都是直接隐藏，不影响播放与翻页本身。

#import "DouyinHeaders.h"

// 视频播放进度条：暂停时出现的那条寻址进度条，直接藏掉。
// 只藏 didMoveToSuperview / layoutSubviews 不够：暂停、点按会让进度条状态机
//（AWEDProgressStateChangeContainer）直接调 setHidden:NO 把它重新显示，
// 不经过 layout。拦截 setHidden 强制 YES 才藏得住。
%hook AWEFeedProgressSlider

- (void)setHidden:(BOOL)hidden {
    %orig(YES);
}

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}

%end

// 图文翻页指示器：照片底部的分段条 / 圆点，直接藏掉。
%hook AWEStoryProgressContainerView

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}

%end

%ctor {
    %init;
}
