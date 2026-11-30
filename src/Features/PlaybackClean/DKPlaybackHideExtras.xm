// DKPlaybackHideExtras.xm — 播放页多余元素隐藏：
// 暂停时出现的视频播放进度条（AWEFeedProgressSlider，含拖动寻址条），
// 图文作品底部的图片翻页指示器（AWEStoryProgressContainerView，分段条 / 圆点）。
// 都是直接隐藏，不影响播放与翻页本身。

#import "DouyinHeaders.h"

// 视频播放进度条：暂停时出现的那条寻址进度条，直接藏掉。
%hook AWEFeedProgressSlider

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

// 搜同款：头文件里没有对应的类/入口（只有「拍同款」，是另一功能），
// 用文字匹配兜底——标题为「搜同款」的按钮出现时直接藏掉。
%hook UIButton

- (void)didMoveToSuperview {
    %orig;
    if ([self.titleLabel.text isEqualToString:@"搜同款"]) self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    if ([self.titleLabel.text isEqualToString:@"搜同款"]) self.hidden = YES;
}

%end

%ctor {
    %init;
}
