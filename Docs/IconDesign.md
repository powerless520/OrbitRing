# OrbitRing 应用图标

![浅色底板上的紫蓝圆环与青绿色折面指针，右侧为 OrbitRing 字标](Brand/lockup.svg)

3.1 开发版使用七片紫蓝色扇区和一枚青绿色指针。指针从圆心指向右上方，和[八项通用工具](../README.md#31-开发版)的八个方向呼应。图标始终保持这一朝向，切换轮盘或暂停监听时不旋转。

关于同名产品、Ring 后缀的取舍和五个候选名，见[品牌命名讨论稿](Naming.md)。

## 在不同屏幕上查看

![macOS 明暗菜单栏、Dock 和 Windows 任务栏、托盘的实际图标尺寸对照](Brand/sizes.svg)

上图使用两个平台导出的图标。系统栏为排版示意，查看原图可对照像素尺寸。

### macOS

- **Dock 与访达**　[OrbitRing.icns](../Resources/OrbitRing.icns) 为 16、32、128、256、512 pt 分别提供 1× 和 2× 图像，最大为 1024 px。[Apple 高分辨率图标说明](https://developer.apple.com/library/archive/documentation/GraphicsAnimation/Conceptual/HighResolutionOSX/Optimizing/Optimizing.html)
- **菜单栏**　[单色模板](Brand/mono.svg) 保留分段与指针，去掉底板、颜色和投影。图形约占 16 pt，置于 18 pt 画布中。[应用](../Sources/OrbitRing/Application.swift) 使用方形系统菜单项和模板着色，适应浅色、深色和选中状态。18 pt 是 OrbitRing 的图标尺寸，菜单项高度由系统决定。[Apple 菜单栏指南](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- **编辑器与引导**　[OrbitRingMark.png](../Resources/OrbitRingMark.png) 使用 64 px 紧凑图，编辑器以 26 pt 显示。

### Windows

[OrbitRing.ico](../Windows/OrbitRing.ico) 内含 18 帧。小图为带透明掩码的 32 位 DIB，64 px 及以上用 PNG。按[微软的图标尺寸表](https://learn.microsoft.com/en-us/windows/apps/design/iconography/app-icon-construction)提供常用档位，另外补齐 175% 的中间尺寸。

| 位置 | 100% | 125% | 150% | 175% | 200% | 250% | 300% | 400% |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 系统托盘、标题栏 | 16 | 20 | 24 | 28 | 32 | 40 | 48 | 64 |
| 任务栏 | 24 | 30 | 36 | 42 | 48 | 60 | 72 | 96 |

表中单位为像素，另有 56、80、128、256 px 帧。[托盘](../Windows/Program.cs)按系统小图标尺寸取图，显示设置变化时重新检查。[编辑器](../Windows/Studio.cs)保持 30 DIP，移到不同缩放比例的屏幕时重新选择图像。两处均按事件更新，无需轮询。

## 源图与尺寸

![图标构造图，标注底板、圆环与右上方向轴](Brand/grid.svg)

| 可编辑源图 | 用途 | 处理方式 |
| --- | --- | --- |
| [app.svg](Brand/app.svg) | 64 px 起的 Mac 图标、56 px 起的 Windows 图标、README | 1024 × 1024 画布，824 × 824 底板。保留分区厚度、投影与指针折面 |
| [compact.svg](Brand/compact.svg) | 28–48 px、Mac 编辑器 | 减轻投影，略微放大图形，保留折面 |
| [tray.svg](Brand/tray.svg) | 16–24 px 彩色小图 | 加宽间隙，增强指针边缘和底板的对比 |
| [mono.svg](Brand/mono.svg) | Mac 菜单栏 | 黑色和透明度定义轮廓，输出 [18 px](../Resources/OrbitRingTemplate.png) 与 [36 px](../Resources/OrbitRingTemplate@2x.png) |

Windows 输出适当减少透明边距，避免托盘中的主体过小。中文和英文首页共用 [256 px 主图](Icon.png)，显示宽度为 96 px。

## 生成和验证

应用构建直接使用已提交的资源。修改图标时，在仓库根目录用 Node.js 和 sharp 重新生成，并检查版本库中的图标与源图是否一致。

```sh
npm install --prefix .build/icon-tools --no-save sharp@0.35.6
node Scripts/make-icons.cjs
node Scripts/make-icons.cjs --check
```

Mac 的 16 pt 和 32 pt 普通屏图像使用 `ic04` 和 `ic05` 分通道 ARGB 编码。其余图像使用 PNG，双倍图写入 144 dpi。验证时同时检查 AppKit 显示和 `iconutil` 导出的普通屏小图。

```sh
iconutil -c iconset -o .build/OrbitRing.iconset Resources/OrbitRing.icns
```

更新源图时同步核对构造图、明暗背景示意、两个平台的应用图标和中英文首页。
