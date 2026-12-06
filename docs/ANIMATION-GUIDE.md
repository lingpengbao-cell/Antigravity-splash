# Antigravity Splash 动画包设计规范

> **适用版本**：Antigravity Splash **3.0.0+** · 接口版本 `apiVersion = 1` · 清单版本 `schemaVersion = 1`
>
> 本文档是一份**完全自包含的设计规范**。只需遵循本文的目录、清单与接口约定，即可开发出兼容 Antigravity Splash 插件的开机动画包，**无需了解插件自身的代码或内部实现**。

---

## 1. 动画包结构与硬约束

一个动画包是一个独立目录，放置到用户动画目录后，在 Antigravity 的 **开机动画** 管理面板 → **动画库** → **刷新** 即可立即识别、预览、调参与启用。

- **Windows 用户动画目录**：`%LOCALAPPDATA%\AntigravitySplash\animations\<id>\`
- **macOS 用户动画目录**：`~/Library/Application Support/AntigravitySplash/animations/<id>/`
- 快捷打开方式：在管理面板的 **动画库** 或 **维护** 页点击 **打开动画文件夹**。

### 目录结构

```text
<id>/
├── manifest.json     # 必需：动画清单与参数声明
├── animation.js      # 必需：脚本入口（文件名可由 manifest.entry 指定）
├── thumb.svg         # 建议：面板缩略图（svg/png/webp/jpg，建议 480×300）
├── styles.css        # 可选：附加样式表（需在 manifest.styles 中声明）
└── assets/           # 可选：图片、字体、JSON 等本地资源
```

### 校验硬约束（不满足将被标记为无效，无法启用）

| 约束项 | 规则 |
|---|---|
| 目录名与 `id` | `id` 必须匹配 `^[a-z0-9][a-z0-9-]{1,40}$`，且**与目录名完全一致** |
| 保留名称 | 不能与内置动画重名（保留 ID：`gemini-hello`、`pulse-dots`、`antigravity`）；以 `_` 开头的目录会被忽略 |
| 路径安全 | `entry`、`styles`、`thumbnail` 必须是包内相对路径，禁止绝对路径或 `..` 路径穿越，且对应文件必须存在 |
| 体积限制 | 缩略图 ≤ `256 KB`；整个目录 > `5 MB` 触发警告，> `20 MB` 判为无效 |
| 网络隔离 | 运行环境禁用联网（严格 CSP），所有图片、字体、脚本必须随包本地存放，禁止 `eval` / `new Function` |

---

## 2. 最小可运行示例

如果只需要快速跑通一个兼容动画，只需以下两个文件（省略 `compact` 与 `minimal` 时，运行时会自动降级与合成）：

### `my-anim/manifest.json`

```json
{
  "schemaVersion": 1,
  "apiVersion": 1,
  "id": "my-anim",
  "name": { "zh-CN": "我的动画", "en": "My Animation" },
  "version": "1.0.0",
  "entry": "animation.js",
  "modes": ["full"],
  "timings": {
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "introMs":   { "type": "integer", "default": 400, "minimum": 0,   "maximum": 3000 },
      "buildMs":   { "type": "integer", "default": 700, "minimum": 100, "maximum": 3000 },
      "holdMinMs": { "type": "integer", "default": 300, "minimum": 0,   "maximum": 3000 },
      "exitMs":    { "type": "integer", "default": 650, "minimum": 200, "maximum": 2000 }
    }
  }
}
```

### `my-anim/animation.js`

```js
(function () {
  'use strict';

  AGSplash.register({
    id: 'my-anim',
    render: function (f, ctx) {
      var g = ctx.g, lib = ctx.lib, ease = lib.ease, C = lib.color;
      var cx = f.width / 2, cy = f.height / 2;
      var r = Math.min(f.width, f.height) * 0.1 * (1 + 0.03 * f.breath);

      if (f.phase === 'exit') r *= 1 + Math.pow(f.exitP, 2) * 7;

      // 1. 绘制主体
      var alpha = ease.outCubic(lib.segment(f.t, 0, Math.max(1, f.timeline.buildStart + f.timeline.buildMs)));
      g.fillStyle = C.rgba([66, 133, 244], alpha);
      g.beginPath();
      g.arc(cx, cy, r, 0, Math.PI * 2);
      g.fill();

      // 2. 退场结束时必须用 bloomColor 铺满主画布
      if (f.phase === 'exit') {
        var cover = ease.inOutCubic(lib.segment(f.exitP, 0.15, 0.55));
        if (cover > 0) {
          var b = ctx.config.bloomColor;
          g.fillStyle = C.rgba([b.r, b.g, b.b], cover);
          g.fillRect(0, 0, f.width, f.height);
        }
      }
    }
  });
})();
```

---

## 3. `manifest.json` 规范

### 3.1 顶层字段

| 字段 | 必需 | 类型 / 约束 | 说明 |
|---|---|---|---|
| `schemaVersion` | 是 | 固定 `1` | 清单格式版本 |
| `apiVersion` | 是 | 固定 `1` | 动画运行时接口主版本 |
| `id` | 是 | `^[a-z0-9][a-z0-9-]{1,40}$` | 必须与目录名一致，不可与内置动画重名 |
| `name` | 是 | 字符串或 `{"zh-CN":"...","en":"..."}` | 动画显示名称（非空） |
| `version` | 是 | 非空语义化版本字符串 | 如 `"1.0.0"` |
| `modes` | 是 | 字符串数组，必须含 `"full"` | 可选附加 `"compact"`、`"minimal"` |
| `timings` | 是 | Schema 对象（见 3.2） | 未实现 `computeTimeline` 时，必须声明 `introMs`、`buildMs`、`holdMinMs`、`exitMs` |
| `params` | 否 | Schema 对象（见 3.2） | 自定义可调参数，管理面板会据此自动生成表单 |
| `entry` | 否 | 相对路径，默认 `"animation.js"` | 入口脚本 |
| `styles` | 否 | 相对路径数组 | 随动画挂载、卸载的附加 CSS 文件 |
| `thumbnail` | 否 | 相对路径（≤ 256 KB） | 面板展示用缩略图（svg / png / webp / jpg） |
| `description` | 否 | 字符串或多语言对象 | 一句话简介 |
| `author` | 否 | 字符串或 `{"name":"...","url":"..."}` | 作者信息 |
| `license` / `tags` | 否 | 字符串 / 字符串数组 | 展示用元信息 |
| `minRuntime` | 否 | 语义化版本字符串 | 最低运行时版本，高于当前版本时判为无效 |
| `themes` | 否 | `["light","dark"]` | 仅供展示；无论怎么声明，深浅两种主题都必须正确退场 |
| `exit.fadeStartAt` | 否 | `0` – `0.95`，默认 `0.64` | `exitP` 达到该值时，窗口开始向桌面/应用淡出 |
| `preload.timeoutMs` | 否 | `100` – `2000`，默认 `800` | `preload` 超时上限（毫秒），超时触发兜底 |
| `ui.showSkipHint` | 否 | 布尔，默认 `true` | `anywhere` 模式是否显示底部跳过按钮 |
| `ui.skipBehavior` | 否 | `anywhere` 或 `buttonOnly`，默认 `anywhere` | 首帧后允许整窗点击或只允许按钮点击。Esc 两种模式均可跳过 |

### 3.2 `timings` 与 `params` 的 Schema 子集

管理面板与校验器共用以下精简 JSON Schema 子集：

- **顶层**：`{ "type": "object", "additionalProperties": false, "properties": { ... } }`。
- **每个属性必须包含 `type` 与 `default`**，且 `default` 本身必须通过该属性的校验。
- **支持的标准关键字**：
  - `type`：`boolean` / `integer` / `number` / `string` / `array`
  - `default`、`enum`、`minimum`、`maximum`、`minLength`、`maxLength`、`pattern`
  - `array` 专用：`items`（元素 `type` 必须为 `"string"`）、`maxItems`
- **支持的界面扩展关键字（管理面板用）**：
  - `x-title` / `x-description`：多语言标题与说明（`{"zh-CN": "...", "en": "..."}`）
  - `x-widget`：`toggle` / `slider` / `number` / `select` / `segmented` / `color` / `text`
  - `x-unit`：`ms` / `px` / `x` / `%`
  - `x-step`：数值步长
  - `x-enumLabels`：枚举值多语言标签
  - `x-order`：表单排序序号
  - `x-advanced`：`true` 时归入高级项

> 用户在面板中修改的参数与时长会先经 Schema 校验并与 `default` 合并，再注入到 `ctx.config.params` 和 `ctx.config.timings`，动画代码中可直接使用，无需重复做类型或范围防御。

---

## 4. JS 接口契约

### 4.1 注册

入口脚本以普通 `<script>`（非 ES Module）加载，执行时必须**同步调用一次** `AGSplash.register(def)`：

```js
(function () {
  'use strict';
  AGSplash.register({
    id: 'my-anim',                                    // 必需，必须等于 manifest.id
    computeTimeline: function (timings, mode, rt) {}, // 可选：返回 { introMs, buildMs, holdMinMs, exitMs }
    preload: async function (ctx) {},                 // 可选：异步加载图片/字体/JSON
    mount: function (ctx) {},                         // 可选：创建 DOM / 离屏图层 / 静态缓存
    render: function (frame, ctx) {},                 // 必需：绘制当前帧（调用前主画布已清空）
    resize: function (size, ctx) {},                  // 可选：视口尺寸变化时重建尺寸相关缓存
    unmount: function (ctx) {}                        // 可选：清理自定义事件或资源
  });
})();
```

- 如需拆分多文件开发，发布前请打包为**单个 IIFE 文件**。
- 各钩子内的 `this` 指向 `def` 本身，可用于缓存静态对象（调色板、图层、`Path2D`、预加载图片），但**禁止保存随帧累加的状态**（见第 5.4 节）。

### 4.2 `ctx` 上下文对象（整个生命周期不变）

| 字段 | 类型 / 说明 |
|---|---|
| `ctx.canvas` / `ctx.g` | 主画布与 2D 上下文。`ctx.g` 已按 DPR 缩放，**绘制一律使用 CSS 像素坐标**；每帧调用 `render` 前运行时会自动清空主画布 |
| `ctx.root` | 动画专属 DOM 容器（铺满窗口，位于主画布下方 `z-index: 2`，主画布为 `3`，跳过提示为 `4`），可放 SVG、HTML 或自定义 WebGL 画布 |
| `ctx.size` | 只读 `{ width, height, dpr, safeArea }`，实时更新。宽、高和安全区内边距使用 CSS 逻辑像素。DPR 受屏幕倍率及 Canvas 像素预算约束。全屏 macOS 窗口可通过 `safeArea.top` 获取刘海安全区高度 |
| `ctx.config` | `{ mode, theme, bloomColor: { r, g, b, hex }, reducedMotion, params, timings, playbackRate }`（时间已换算倍速，切勿再乘 `playbackRate`） |
| `ctx.locale` / `ctx.t(map)` | 当前语言（如 `zh-CN` / `en`）及多语言取值函数 |
| `ctx.assets` | 本地资源加载器（见 4.4） |
| `ctx.lib` | 内置工具库（见 4.5） |
| `ctx.log(level, msg)` | 写入日志（`level`：`info` / `warn` / `error`） |

### 4.3 `frame` 帧状态对象（每帧生成）

| 字段 | 说明 |
|---|---|
| `t` | **时间轴位置（ms，已乘倍速）**。`full` 模式从 `0` 开始；**`compact` 模式从 `timeline.buildStart` 开始**；`minimal` 模式从 `0` 开始；`wait` 阶段固定为 `timeline.gateAt`；`exit` 阶段为 `gateAt + phaseT` |
| `clock` | **连续环境时钟（ms，已乘倍速）**，从播放开始持续递增，`wait` 阶段不停，适合旋转、流光等持续效果 |
| `dt` | 距上一帧的增量（ms，上限 `100`）。仅供特殊参考，**不要用于位置累加** |
| `phase` | `'intro' \| 'build' \| 'hold' \| 'wait' \| 'exit'` |
| `phaseT` | 进入当前阶段后经过的时间（ms） |
| `phaseP` | 当前阶段进度 `0–1`（`wait` 阶段恒为 `0`，`exit` 阶段等于 `exitP`） |
| `exitP` | 退场进度 `0–1`（进入 `exit` 前恒为 `0`） |
| `waitMs` | 已等待时长（ms，未进入等待为 `0`，进入退场后保持不变） |
| `breath` | 呼吸曲线值 `-1` 到 `1`（由运行时计算并平滑衰减，见 5.2） |
| `timeline` | `{ introMs, buildMs, holdMinMs, exitMs, buildStart, holdStart, gateAt }` |
| `mode` / `theme` | 本帧模式与主题 |
| `width` / `height` / `dpr` | 本帧 CSS 像素宽高与 DPR |
| `appReady` | 宿主应用是否就绪（只供参考，不要据此分支改变画面） |

### 4.4 `ctx.assets` 资源加载

仅在 `preload(ctx)` 中调用，不要在 `render` 中触发异步加载：

- `ctx.assets.url(rel)`：将包内相对路径转为完整地址
- `await ctx.assets.loadImage(rel)`：返回已解码的 `HTMLImageElement`（自动设置 `crossOrigin = 'anonymous'`）
- `await ctx.assets.loadFont(family, rel, descriptors?)`：通过 `FontFace` 加载并注册到 `document.fonts`
- `await ctx.assets.loadJSON(rel)` / `await ctx.assets.loadText(rel)`：读取包内 JSON 或文本文件

### 4.5 `ctx.lib` 内置工具库

```js
lib.clamp01(v) / lib.clamp(v, min, max) / lib.lerp(a, b, t) / lib.invLerp(a, b, v)
lib.smoothstep(e0, e1, x)
lib.segment(x, start, dur)             // = clamp01((x - start) / dur)
lib.ease.linear / inQuad / outQuad / inOutQuad / inCubic / outCubic / inOutCubic / inOutSine / outExpo
lib.random(seed)                       // 确定性伪随机生成器（mulberry32），返回 () => 0..1
lib.color.googlePalette()              // [[66,133,244],[234,67,53],[251,188,5],[52,168,83]]
lib.color.sampleCycle(palette, phase)  // 循环插值，返回 [r, g, b]
lib.color.mix(rgbA, rgbB, t)           // 返回 [r, g, b]
lib.color.whiten(rgb, k)               // 向白色混合，返回 [r, g, b]
lib.color.rgba(rgb, alpha)             // 返回 'rgba(r,g,b,a)'
lib.color.hexToRgb('#4285F4')          // 返回 [66, 133, 244]
lib.createLayer({ scale: 0.5 })        // 离屏图层（0 < scale <= 2），自动跟随窗口缩放
```

`createLayer` 返回 `{ canvas, g, width, height, scale, clear() }`，其 `g` 同样按 CSS 像素坐标绘制，合成到主画布时使用 `ctx.g.drawImage(layer.canvas, 0, 0, frame.width, frame.height)`。主画布和离屏图层共用像素预算，新增图层可能降低有效 DPR 并重新分配画布。建议在 `mount` 中创建所需图层，再绘制需缓存的内容。

---

## 5. 阶段、模式、主题与确定性规范

### 5.1 五阶段状态机与时间轴

```text
buildStart = introMs
holdStart  = introMs + buildMs
gateAt     = holdStart + holdMinMs
```

| 阶段 | 触发条件 | 绘制要求 |
|---|---|---|
| `intro` | 仅 `full` 模式（`0 <= t < buildStart`） | 开场动画。**`compact` 模式会跳过此段，不能有开场元素残留** |
| `build` | `buildStart <= t < holdStart` | 主体构建。`compact` 模式从本阶段第一帧开始，需能从纯黑底自然出现 |
| `hold` | `holdStart <= t < gateAt` | 主画面稳定展示，至少持续 `holdMinMs` |
| `wait` | 到达 `gateAt` 但应用尚未就绪（时长不定，可能 0s 到 8s+） | **必须无缝循环**；从 `hold` 进入及切换到 `exit` 均不可跳帧 |
| `exit` | 就绪或超时后触发（`0 <= exitP <= 1`） | `full` / `compact` 模式下，**`exitP = 1` 时主画布必须完全铺满 `ctx.config.bloomColor`** |

- 建议总时长：`full` 模式 ≤ `5000 ms`，`compact` 模式 ≤ `3000 ms`。
- **跳过**：用户点击、按 `Esc` 或空格时由运行时直接冻结画面并淡出，动画无需处理跳过逻辑。

### 5.2 呼吸值 `frame.breath`

- `wait` 阶段（`full` / `compact`）：`breath = sin(2π × waitMs / breathPeriodMs)`，初始为 `0`，与 `hold` 无缝衔接。
- `exit` 阶段：进入退场后的前 `150 ms` 内从当前值平滑衰减至 `0`。
- 其余阶段及 `minimal` 模式：恒为 `0`。

直接用 `1 + 0.03 * frame.breath` 驱动缩放或光晕起伏，即可天然满足零跳帧与无缝循环。

### 5.3 模式降级与退场主题

- **`compact` 模式**：若 `manifest.modes` 未声明 `"compact"`，运行时自动回退为 `"full"`。
- **`minimal` 模式（无障碍 / 减少动态效果）**：
  - 若 `manifest.modes` **未声明** `"minimal"`：运行时自动在 `t = gateAt` 处渲染一张静态 `hold` 画面并做透明度淡入淡出。
  - 若**声明**了 `"minimal"`：仅允许透明度变化，**禁止位移、缩放、旋转和退场铺色**；退场从 `exitP = 0` 即由窗口淡出完成。
- **退场与 `bloomColor`**：
  - `exitP` 达到 `manifest.exit.fadeStartAt`（默认 `0.64`）时窗口开始淡出，因此应在 `fadeStartAt` 前让 `bloomColor` 基本覆盖画面，到 `exitP = 1` 时 **100% 均匀铺满主画布**。
  - 浅色主题默认 `#FFFFFF`，深色主题默认 `#1F1F1F`。**深色主题下禁止出现大面积纯白强闪**。
  - 若在 `ctx.root` 中使用 WebGL/SVG，退场铺色仍画在主画布 `ctx.g`（`z-index: 3`）上即可自然遮盖底层内容并通过自动检查。

### 5.4 确定性渲染与性能预算

**核心规则：`render(frame, ctx)` 的输出必须完全由 `frame`、`ctx.config` 和预加载资源决定。**

| 禁止 | 替代方案 |
|---|---|
| `Math.random()` | 在 `mount` 中用 `ctx.lib.random(seed)` 预生成固定数组 |
| `Date.now()` / `performance.now()` | 使用 `frame.t` 或 `frame.clock` |
| `x += v * frame.dt` 逐帧累加 | 直接由时间公式计算 `x = x0 + v * frame.t` |
| 自己调用 `requestAnimationFrame` / `setTimeout` | 所有动画节奏由 `render` 驱动 |
| 依赖 `localStorage` / Cookie / 音频 | 禁止持久化存储与播放声音 |

**性能预算（1920×1080, dpr=1）**：平均帧耗时 ≤ `8 ms`，最大帧耗时 ≤ `16 ms`。建议：大面积发光绘制到 `createLayer({ scale: 0.5 })` 后整层模糊；给 `shadowBlur` 设置上限（如 `Math.min(48, r * 0.8)`）；不变的 `Path2D` 在 `mount`/`resize` 中缓存；尺寸优先采用 `Math.min(frame.width, frame.height)` 的相对比例，避免写死像素。

---

## 6. 调试、自动检查与完整示例

### 6.1 开发调试窗口（`--dev`）

在命令行启动开发窗口（不触发冷启动，可自由缩放、拖动时间轴、切换模式/主题/倍速/尺寸、模拟 `app-ready`、查看帧耗时并运行自动检查）：

```powershell
# Windows
$install = Get-Content "$env:LOCALAPPDATA\AntigravitySplash\install-info.json" -Raw | ConvertFrom-Json
& (Join-Path $install.runtimeDir 'AntigravitySplash.exe') --dev --animation my-anim
```

```bash
# macOS
/Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash --dev --animation my-anim
```

### 6.2 自动检查验收标准（`--dev` 窗口一键运行）

| 检查项 | 判定条件 |
|---|---|
| 确定性 | 同一 `frame` 连续渲染两次，主画布像素哈希完全一致 |
| 退场终态 | `full` / `compact` 模式在 `exitP = 1` 时，主画布四角与中心 5 点均等于 `bloomColor`（RGB 误差 ≤ ±3） |
| 帧耗时 | `1920×1080`、`dpr=1` 采样平均 ≤ `8 ms` 且最大 ≤ `16 ms`（超预算给警告/失败） |
| 尺寸适应 | `1920×1080`、`1440×900`、`480×800`、`3840×2160` 均无报错，且 `t = gateAt` 画面非全黑空白 |
| 模式覆盖 | `manifest.modes` 声明的所有模式均可正常加载与渲染 |

> 生产环境中，若动画在加载、`preload`（含超时）、`mount` 或退场前的 `render` 中抛出异常，运行时会自动兜底切换至内置动画播放，不会阻塞应用启动。

### 6.3 完整多模式示例：`pulse-dots`

支持 `full` / `compact` / `minimal` 三模式、自定义子段时长（`computeTimeline`）与 3 个可调参数。

#### `manifest.json`

```json
{
  "schemaVersion": 1,
  "apiVersion": 1,
  "id": "pulse-dots",
  "name": { "zh-CN": "四色光点汇聚", "en": "Pulse Dots" },
  "description": {
    "zh-CN": "Google 四色光点旋转汇聚成流光光球，再放大穿入界面。",
    "en": "Four Google-colored dots spiral into a glowing orb, then zoom into the app."
  },
  "version": "1.0.0",
  "entry": "animation.js",
  "thumbnail": "thumb.svg",
  "modes": ["full", "compact", "minimal"],
  "exit": { "fadeStartAt": 0.7 },
  "preload": { "timeoutMs": 800 },
  "timings": {
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "introMs":    { "type": "integer", "default": 500, "minimum": 0,   "maximum": 3000, "x-unit": "ms", "x-order": 1, "x-title": { "zh-CN": "光点淡入", "en": "Dots fade-in" } },
      "convergeMs": { "type": "integer", "default": 700, "minimum": 100, "maximum": 3000, "x-unit": "ms", "x-order": 2, "x-title": { "zh-CN": "旋转汇聚", "en": "Converge" } },
      "mergeMs":    { "type": "integer", "default": 450, "minimum": 100, "maximum": 2000, "x-unit": "ms", "x-order": 3, "x-title": { "zh-CN": "融合成光球", "en": "Merge" } },
      "holdMinMs":  { "type": "integer", "default": 300, "minimum": 0,   "maximum": 3000, "x-unit": "ms", "x-order": 4, "x-title": { "zh-CN": "最短静止", "en": "Min hold" } },
      "exitMs":     { "type": "integer", "default": 700, "minimum": 200, "maximum": 2000, "x-unit": "ms", "x-order": 5, "x-title": { "zh-CN": "放大退场", "en": "Exit zoom" } }
    }
  },
  "params": {
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "ringRadius": { "type": "number",  "default": 0.18, "minimum": 0.08, "maximum": 0.3, "x-widget": "slider", "x-step": 0.01, "x-order": 1, "x-title": { "zh-CN": "环半径", "en": "Ring radius" } },
      "spinSpeed":  { "type": "number",  "default": 0.6,  "minimum": 0,    "maximum": 2,   "x-widget": "slider", "x-step": 0.1,  "x-unit": "x", "x-order": 2, "x-title": { "zh-CN": "旋转速度", "en": "Spin speed" } },
      "showRing":   { "type": "boolean", "default": true, "x-widget": "toggle", "x-order": 3, "x-title": { "zh-CN": "显示参考环", "en": "Show guide ring" } }
    }
  }
}
```

#### `animation.js`

```js
(function () {
  'use strict';

  var TAU = Math.PI * 2;

  AGSplash.register({
    id: 'pulse-dots',

    computeTimeline: function (tm, mode, rt) {
      if (mode === 'minimal') {
        return { introMs: 0, buildMs: rt.minimalInMs, holdMinMs: 0, exitMs: rt.minimalOutMs };
      }
      return {
        introMs: tm.introMs,
        buildMs: tm.convergeMs + tm.mergeMs,
        holdMinMs: tm.holdMinMs,
        exitMs: tm.exitMs
      };
    },

    mount: function (ctx) {
      this.palette = ctx.lib.color.googlePalette();
    },

    render: function (f, ctx) {
      var g = ctx.g, lib = ctx.lib, ease = lib.ease, C = lib.color;
      var p = ctx.config.params, tm = ctx.config.timings, tl = f.timeline;
      var W = f.width, H = f.height, cx = W / 2, cy = H / 2;
      var unit = Math.min(W, H), ringR = unit * p.ringRadius, dotR = unit * 0.022;
      var minimal = (f.mode === 'minimal');

      var appear = (f.mode === 'full')
        ? ease.outCubic(lib.segment(f.t, 0, tl.introMs))
        : ease.outCubic(lib.segment(f.t, tl.buildStart, 200));
      var converge = ease.inOutCubic(lib.segment(f.t, tl.buildStart, tm.convergeMs));
      var merge = ease.outCubic(lib.segment(f.t, tl.buildStart + tm.convergeMs, tm.mergeMs));
      var spin = f.clock * 0.001 * p.spinSpeed * TAU * 0.25;

      if (!minimal && merge < 1) {
        if (p.showRing) {
          g.save();
          g.globalAlpha = 0.18 * appear * (1 - converge);
          g.strokeStyle = '#ffffff';
          g.lineWidth = 1.5;
          g.beginPath();
          g.arc(cx, cy, ringR, 0, TAU);
          g.stroke();
          g.restore();
        }
        var r = ringR * (1 - converge * 0.82);
        for (var i = 0; i < 4; i++) {
          var a = spin + converge * TAU * 0.75 + i * TAU / 4;
          drawDot(g, C, cx + Math.cos(a) * r, cy + Math.sin(a) * r, dotR * (1 + merge), this.palette[i], appear * (1 - merge));
        }
      }

      var orbAlpha = minimal ? ease.outCubic(lib.segment(f.t, 0, tl.buildMs)) : merge;
      if (orbAlpha > 0) {
        var orbR = ringR * 0.42 * (1 + 0.04 * f.breath);
        if (f.phase === 'exit' && !minimal) orbR *= 1 + Math.pow(f.exitP, 2.2) * 9;
        drawOrb(g, C, cx, cy, orbR, this.palette, f.clock, orbAlpha);
      }

      if (f.phase === 'exit' && !minimal) {
        var cover = ease.inOutCubic(lib.segment(f.exitP, 0.15, 0.6));
        if (cover > 0) {
          var b = ctx.config.bloomColor, rgb = [b.r, b.g, b.b];
          var grad = g.createRadialGradient(cx, cy, 0, cx, cy, Math.hypot(cx, cy));
          grad.addColorStop(0, C.rgba(rgb, cover));
          grad.addColorStop(1, C.rgba(rgb, cover * cover));
          g.fillStyle = grad;
          g.fillRect(0, 0, W, H);
        }
      }
    }
  });

  function drawDot(g, C, x, y, r, rgb, alpha) {
    if (alpha <= 0.002) return;
    var grad = g.createRadialGradient(x, y, 0, x, y, r * 3);
    grad.addColorStop(0, C.rgba(rgb, alpha));
    grad.addColorStop(0.35, C.rgba(rgb, alpha * 0.8));
    grad.addColorStop(1, C.rgba(rgb, 0));
    g.fillStyle = grad;
    g.beginPath();
    g.arc(x, y, r * 3, 0, TAU);
    g.fill();
  }

  function drawOrb(g, C, cx, cy, r, palette, clock, alpha) {
    var phase = clock * 0.00055, a = phase * TAU;
    var gx = Math.cos(a) * r, gy = Math.sin(a) * r;
    var lg = g.createLinearGradient(cx - gx, cy - gy, cx + gx, cy + gy);
    for (var i = 0; i < 4; i++) lg.addColorStop(i / 3, C.rgba(C.sampleCycle(palette, phase + i * 0.25), 1));
    g.save();
    g.globalAlpha = alpha;
    g.shadowColor = C.rgba(C.sampleCycle(palette, phase + 0.12), 0.9);
    g.shadowBlur = Math.min(48, r * 0.8);
    g.fillStyle = lg;
    g.beginPath();
    g.arc(cx, cy, r, 0, TAU);
    g.fill();
    g.restore();
  }
})();
```
