# 澜影 图标设计规范（磨砂玻璃 / Glassmorphism）

## 一、设计概念

主体：**多层磨砂玻璃叠出的播放三角**，背后是**胶片齿孔玻璃板**（短剧/电影语汇），
底色为深夜青黑，左上薄荷绿光斑（#3DDC97）、右下湖蓝光斑（#3484FF）透过玻璃被模糊折射。
无文字、无字母；小尺寸只保留「玻璃方板 + 玻璃三角」。

## 二、设计令牌（1024 画布）

### 2.1 背景（第 0 层）

| 项 | 值 |
|---|---|
| 基色渐变 | `linear-gradient(160deg, #101823 0%, #0C1018 46%, #080B10 100%)` |
| 左上光斑 | 560px @ (22%,16%) `rgba(61,220,151,0.42)` → 0 @62% |
| 右下光斑 | 620px @ (86%,88%) `rgba(52,132,255,0.34)` → 0 @66% |
| 辅助光斑 | 360px @ (50%,45%) `rgba(255,120,190,0.34)` → 0 @70% |
| 主色 / 辅色 | `#3DDC97`（薄荷绿，取自启动动画）/ `#3484FF`（湖蓝） |
| 底部反光 | 高 260px `#3DDC97` 10% → 0 |

### 2.2 玻璃三层（自后向前）

| 层 | 尺寸 / 位置 | 圆角 | 旋转 | 透明度 | 模糊 / 饱和 |
|---|---|---|---|---|---|
| 玻璃板 A（胶片条） | 652×724 @ (186,150) | 120 | −10° | .90 | blur 46 / sat 165% |
| 玻璃板 B | 552×632 @ (236,196) | 96 | +6° | .72 | 同上 |
| 主玻璃板 | 500×548 @ (262,238) | 88 | 0 | 1 | blur 54 / sat 180% |

玻璃通用配方（四件套，缺一不可）：

```
填充  linear-gradient(135deg, rgba(255,255,255,.20) 0%, rgba(255,255,255,.07) 42%, rgba(255,255,255,.12) 100%)
边框  1.5px solid rgba(255,255,255,.30)     ← 主玻璃板 .40
高光  inset 0 1px 0 rgba(255,255,255,.55)  ← 顶缘 1px 亮边
投影  0 30px 80px rgba(0,0,0,.45)           ← 主玻璃板另加 0 0 120px rgba(61,220,151,.16) 外发光
```

### 2.3 表面细节

| 元素 | 规格 |
|---|---|
| 斜向高光带 | 旋转 24°，宽 240，白 .42 → 0，blur 2px，opacity .55（右侧再一条宽 90、白 .22） |
| 噪点 | `feTurbulence` fractalNoise，baseFrequency .9，numOctaves 2，opacity .075，`mix-blend-mode: overlay` |
| 胶片齿孔 | 34×34，圆角 10，`rgba(11,14,19,.55)`，内描边 `rgba(255,255,255,.22)`，每列 8 个、间距 34，左右各一列 |
| 顶部弧光 | 764×300 椭圆，仅上缘 2px `rgba(255,255,255,.22)` |

### 2.4 播放三角（唯一主体）

| 项 | 规格 |
|---|---|
| 外形 | 300×344，`clip-path: polygon(4% 2%, 98% 50%, 4% 98%, 16% 50%)`（左缘收腰） |
| 外三角填充 | `linear-gradient(135deg, rgba(255,255,255,.90) → rgba(214,255,238,.46) 40% → rgba(61,220,151,.55))` |
| 外发光 | `drop-shadow(0 0 26px rgba(61,220,151,.65)) + drop-shadow(0 14px 26px rgba(0,0,0,.45))` |
| 内三角 | 180×200，同 clip-path，`rgba(255,255,255,.55) → rgba(61,220,151,.18)`，外层白 `drop-shadow 12px`，opacity .85 |
| 对齐铁律 | 内外三角**重心重合**（三角形重心在 x = 35% 处）→ 内三角相对外三角 `left = 188px, top = 174px`（在 500×548 容器坐标系内） |
| 重心居中 | 外三角容器相对主玻璃板居中：`margin-left: 46px`（因三角形质心偏左 15% 宽） |

### 2.5 圆角与安全区

- 圆角：**230px / 1024 = 22.5%**（iOS 风格超椭圆近似；Android 用系统遮罩）。
- 主体（主玻璃板外沿）占画布约 74%，重心在画布中心 (512,512)。
- Android 自适应前景：整体 `scale(0.64)` + `translateY(-64px)`，符号落在 66% 安全圆内（实测 alpha bbox 566×604，居中）。
- 不自带边框描边；圆角外必须透明。

## 三、交付文件

```
icons/
├─ icon-square-1024.png              全幅方形母版（1024，无圆角）
├─ icon-rounded-1024.png             圆角母版（R=230）
├─ sizes/icon-rounded-{512,432,192,144,96,72,48}.png
├─ icon-adaptive-background.png      Android 自适应背景层（1024 全幅底图）
├─ icon-adaptive-foreground.png      Android 自适应前景层（1024 透明底、已缩至安全区）
├─ preview-sizes.png                 深色底尺寸阶梯预览（432→48）
├─ preview-adaptive-safe.png         自适应合成 + 66% 安全圆示意
├─ preview-adaptive-circle.png       圆形遮罩预览
└─ src/{icon,adaptive,bg}.html       源文件（HTML+CSS，chromium 截图生成）
```

### 3.1 Android 落点（若要接进工程）

| 用例 | 文件 → 路径 |
|---|---|
| legacy / launcher | `ic_launcher.png` → `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/` 对应 48/72/96/144/192 |
| adaptive 背景 | `drawable/ic_launcher_background.png` 用 `icon-adaptive-background.png` |
| adaptive 前景 | `drawable/ic_launcher_foreground.png` 用 `icon-adaptive-foreground.png` |
| Play 商店 | `512×512` 用 `icon-rounded-512.png` |

`mipmap-anydpi-v26/ic_launcher.xml`：

```xml
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@drawable/ic_launcher_background"/>
  <foreground android:drawable="@drawable/ic_launcher_foreground"/>
</adaptive-icon>
```

> 适配说明：系统不会为自适应前景做背景模糊，前景层玻璃折光靠自身渐变表达；若想要强玻璃感，
> 优先用 **legacy 路径**（`icon-rounded-*` 直接作 `ic_launcher.png`，MIUI 也不裁圆角）。

## 四、重生命令（容器内可复现）

```bash
/usr/bin/chromium --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage \
  --hide-scrollbars --force-device-scale-factor=1 --window-size=1024,1024 \
  --screenshot=/tmp/icon/icon-a.png file:///tmp/icon/icon.html

# 透明底自适应前景（透明底 + --default-background-color=00000000）
/usr/bin/chromium --headless=new ... --default-background-color=00000000 \
  --screenshot=/tmp/icon/adaptive-fg.png file:///tmp/icon/adaptive.html
```

圆角与多尺寸由 PIL 生成（`rounded_rectangle radius=230` → `LANCZOS` 缩放）。

## 五、禁用形态（图标相关）

- 不加文字/字母/汉字（「澜影」字标留给启动页）。
- 不加电视、遥控器、leanback 语汇（本项目只做手机版）。
- 不在角上贴 VIP / 角标 / 版本号。
- 不用纯白描边圆角方框（防「磨砂」退化成普通线框）。

## 六、校验清单

- [x] 1024 母版，sRGB，RGBA
- [x] 重心居中，主体占比 ≈74%
- [x] 三层玻璃齐（填充 / 边框 / 高光 / 投影 / 模糊）
- [x] 内外三角重心重合
- [x] 48px 下三角仍可辨（preview-sizes.png 最右）
- [x] 圆角外透明、无白边
- [x] 自适应前景在 66% 安全圆内
