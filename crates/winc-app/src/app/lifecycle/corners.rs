//! 窗口圆角：读取系统窗口四角的圆角，并据此确定贴近窗口四角的卡片的圆角。

use super::*;

/// 与窗口圆角同心的卡片圆角，相对窗口圆角半径的下限（比例）。
///
/// 取自调参：Windows 11 的窗口圆角为 8，减去卡片外边距 `ISLAND_MARGIN`（6）后只剩 2，
/// 卡片的角接近直角；取一半时为 4，仍能看出圆角。
const MIN_CONCENTRIC: f32 = 0.5;

/// Linux 无系统标题栏的窗口在普通窗口状态下的圆角半径（系统逻辑像素）。
///
/// 取 `RADIUS_CARD`（12）：与设置浮层卡片、独立设置窗口里的分组卡片一致。贴近窗口角的侧栏、
/// 编辑区卡片会按同心圆角缩进 `ISLAND_MARGIN`（6）得到 6，使 6 像素的窗口边距在圆弧处等宽，
/// 内层卡片与外框的圆角同心；设置面板打开时，卡片圆角也与窗口外角一致。
#[cfg(target_os = "linux")]
const LINUX_CORNER_RADIUS: f32 = RADIUS_CARD;

impl App {
    /// 按系统窗口更新 `WindowState::corner_radii`；全屏时窗口没有圆角。
    ///
    /// 在窗口创建、大小改变（含最大化、贴靠与全屏的切换）和窗口装饰改变时调用。
    /// Linux 上用应用自己的标题栏时，圆角由应用绘制：只在普通窗口状态、没有背景图且渲染器能保留
    /// 透明度时启用透明圆角；最大化、全屏或使用系统标题栏时回到不透明直角窗口。
    pub(in crate::app) fn sync_window_corners(&mut self) {
        #[cfg(target_os = "linux")]
        {
            let rounded = self.window.handle.is_some()
                && self.window.alpha
                && self.window.controls
                && !self.window.fullscreen
                && !self.window_maximized()
                && self
                    .config
                    .ui_background_image
                    .as_deref()
                    .is_none_or(str::is_empty);
            let transparent = match &mut self.frame.renderer {
                Some(renderer) => {
                    renderer.set_transparent(rounded);
                    rounded && renderer.is_transparent()
                }
                None => false,
            };
            self.window.corner_radii = if transparent {
                [LINUX_CORNER_RADIUS; 4]
            } else {
                [0.0; 4]
            };
        }
        #[cfg(not(target_os = "linux"))]
        {
            self.window.corner_radii = match &self.window.handle {
                Some(_) if self.window.fullscreen => [0.0; 4],
                #[cfg(windows)]
                Some(window) => {
                    [crate::windows::corner_radius(window, self.window.corners_supported); 4]
                }
                #[cfg(target_os = "macos")]
                Some(window) => crate::macos::window_corner_radii(window),
                _ => [0.0; 4],
            };
        }
    }

    /// 返回卡片 `card` 四角的圆角半径（逻辑像素，顺序为左上、右上、右下、左下）。
    ///
    /// 卡片的角与窗口的圆角相距（两个方向上都）小于窗口圆角的半径时，与窗口圆角同心：半径为
    /// 窗口圆角减去相距的距离，且不小于 [`MIN_CONCENTRIC`] 倍的窗口圆角。其余的角，以及窗口
    /// 没有圆角（最大化、贴靠、全屏）时，半径为 `RADIUS_ISLAND`。
    pub(crate) fn island_corners(&self, card: Rect) -> [f32; 4] {
        let zoom = self.zoom();
        let window = self.layout.window;
        let left = card.x - window.x;
        let top = card.y - window.y;
        let right = window.right() - card.right();
        let bottom = window.bottom() - card.bottom();
        // 卡片可能因舍入越出窗口边缘不到半个逻辑像素，仍按贴边处理。
        let corner = |outer: f32, dx: f32, dy: f32| {
            let outer = outer / zoom;
            let near = |gap: f32| (-0.5..outer).contains(&gap);
            if outer > 0.0 && near(dx) && near(dy) {
                (outer - dx.max(dy).max(0.0)).max(outer * MIN_CONCENTRIC)
            } else {
                RADIUS_ISLAND
            }
        };
        let [top_left, top_right, bottom_right, bottom_left] = self.window.corner_radii;
        [
            corner(top_left, left, top),
            corner(top_right, right, top),
            corner(bottom_right, right, bottom),
            corner(bottom_left, left, bottom),
        ]
    }
}
