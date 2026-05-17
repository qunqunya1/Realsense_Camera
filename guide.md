# RealSense D405（ARM 机器人部署）指南

适用场景：
- 机器人端 ARM64（如 Jetson / RK3588 / 树莓派 64 位）
- USB 3.0 直连
- ROS2 采集并发布 RGB 原图（bgr8）+ 深度原图（16UC1）

---

## 1. 部署前硬件检查（最重要）

1. **必须是 USB3 链路**（不是 480M）
   - 执行：`lsusb -t`
   - 期望看到相机在 `5000M`（或更高）
2. 使用**短、粗、数据质量好的 USB3 线**，尽量直连主板口，不走廉价 Hub
3. 机器人供电要稳，避免负载波动导致相机掉流
4. 固定线缆，防震动松动

---

## 2. ARM 平台软件栈建议

1. OS 建议 Ubuntu 22.04（ROS2 Humble 常见）
2. 安装 ROS2 + OpenCV + numpy
3. **librealsense 在 ARM 上优先走源码编译**（比 pip 稳定）
4. 确保 udev 规则生效，否则普通用户可能无权限访问相机

---

## 3. 常见坑位与建议

### 3.1 `pyrealsense2` 在 ARM 不稳定/无轮子
- 现象：能 import，但运行掉流/超时
- 建议：
  - 用同一套 `librealsense + pyrealsense2` 版本
  - 优先源码编译并在机器人本机验证 `realsense-viewer`

### 3.2 带宽和延迟平衡
- 当前发布端默认：`1280x720@30`
- 若设备链路或 CPU 不稳定，再手动降到 `640x480@30`
- 低延迟 QoS：`BEST_EFFORT + KEEP_LAST(1)`
- 深度保持 `16UC1`（不要有损压缩）

### 3.3 CPU 与调度
- ARM 平台建议：
  - 性能模式（如 Jetson `nvpmodel` + `jetson_clocks`）
  - 关闭不必要后台服务
  - 日志级别不要太高，避免刷日志影响实时性

### 3.4 时间同步
- 采集端和机器人控制端尽量 NTP 同步
- 记录时间戳时统一使用 ROS 时间

---

## 4. 上线前验收清单

1. `lsusb -t` 确认为 USB3 速率
2. 连续运行 30 分钟无超时风暴
3. 发布端 `rx/pub` 计数持续增长
4. 订阅端窗口稳定、无明显丢帧卡顿
5. 数据落盘（JPG + 16bit PNG）可回放

---

## 5. 推荐启动参数（机器人）

### 质量优先（默认）
- `width=1280 height=720 fps=30`

### 稳定优先
- `width=640 height=480 fps=30`

---

## 6. 启动流程（按这个顺序）

以下流程假设工程目录为 `~/realsense_camera`。

### Step -1：首次部署先创建环境（只做一次）

1. 进入目录：`cd ~/realsense_camera`
2. 根据 yml 创建环境：`conda env create -f coda.yml`
3. 激活环境：`conda activate realsense-arm`
4. 验证依赖：`python3 -c "import cv2, numpy, pyrealsense2; print('ok')"`

> 说明：`coda.yml` 只管理 Python 侧依赖。`rclpy`、`sensor_msgs` 等 ROS2 包仍需通过系统 ROS2 安装（如 `/opt/ros/humble`）。

### Step 0：连接与链路确认

1. 插好 D405（USB3 口，尽量直连）。
2. 执行：`lsusb -t`。
3. 确认相机链路是 `5000M`（或更高），不是 `480M`。

### Step 1：终端 A 启动发布端

1. `cd ~/realsense_camera`
2. （若使用 conda）`conda activate realsense-arm`
3. `source /opt/ros/humble/setup.bash`
4. 确认 H.265 GStreamer 插件可用：

```bash
gst-inspect-1.0 x265enc h265parse rtph265pay
```

如果缺插件，Ubuntu/ROS Humble 常用安装方式：

```bash
sudo apt install gstreamer1.0-plugins-bad gstreamer1.0-libav
```

5. 启动 H.265 发布节点（默认建议先走软件编码稳定档位，不发布深度图）：

```bash
python3 realsense_camera.py --ros-args \
  -p width:=640 -p height:=480 -p fps:=30 \
  -p rgb_transport:=h265_udp \
  -p depth_transport:=none \
  -p h265_host:=10.0.1.2 \
  -p h265_port:=5600 \
  -p h265_bitrate_kbps:=2500 \
  -p show_preview:=true
```

6. 观察日志，确认出现 `H.265 RTP/UDP 视频流已启动`，且持续输出“状态: 正常接收中”，`rx/pub` 持续增长。

软件编码建议优先用这两档：

```bash
WIDTH=640 HEIGHT=480 FPS=30 bash scripts/start_publishers_dual.sh
WIDTH=1280 HEIGHT=720 FPS=15 bash scripts/start_publishers_dual.sh
```

### Step 2：终端 B 接收 H.265 视频流

默认同时接收右相机 `5600` 和左相机 `5602`：

```bash
bash scripts/receive_h265_dual.sh
```

接收端会默认打印两类信息：
- 分辨率：在 `video/x-raw, width=..., height=...` 的 caps 日志里
- 帧率：在 `last-message = rendered: ..., current: ..., average: ...` 的 FPS 日志里

只接右相机：

```bash
RECEIVE_LEFT=false bash scripts/receive_h265_dual.sh
```

只接左相机：

```bash
RECEIVE_RIGHT=false bash scripts/receive_h265_dual.sh
```

录制 10 秒 H.265 文件，不重新编码：

```bash
RECORD=true RECORD_SECONDS=10 bash scripts/receive_h265_dual.sh
```

只录右相机：

```bash
RECORD=true RECORD_SECONDS=10 RECEIVE_LEFT=false bash scripts/receive_h265_dual.sh
```

录制结果默认保存在 `./recordings`，脚本结束后会打印每个文件的字节数。

双相机脚本默认右相机 `5600`、左相机 `5602`。如果接收端在另一台机器，把发布端的 `h265_host` 或脚本环境变量 `H265_HOST` 设置成接收端 IP。接收脚本可用 `RIGHT_PORT`、`LEFT_PORT`、`VIDEO_SINK`、`LATENCY_MS`、`SHOW_FPS`、`SHOW_CAPS` 调整端口、显示后端、缓冲延迟和检测输出；发布脚本可用 `WIDTH`、`HEIGHT`、`FPS` 调整软件编码档位。

### Step 3：ROS JPEG/Depth 模式（可选）

如果仍要走 ROS topic 并保存图像，可改回 JPEG 压缩 RGB + raw depth：

```bash
python3 realsense_camera.py --ros-args \
  -p width:=1280 -p height:=720 -p fps:=30 \
  -p rgb_transport:=compressed \
  -p rgb_compressed_topic:=rgb/image_compressed \
  -p rgb_jpeg_quality:=80 \
  -p depth_transport:=raw \
  -p depth_topic:=depth/image_raw
```

### Step 3.1：H.265 双相机脚本配置

默认启动 H.265，且不发布深度：

```bash
bash scripts/start_publishers_dual.sh
```

降低码率：

```bash
H265_BITRATE_KBPS=1200 bash scripts/start_publishers_dual.sh
```

发送到远端接收机：

```bash
H265_HOST=192.168.1.50 bash scripts/start_publishers_dual.sh
```

### Step 4：停止顺序

1. 先 `Ctrl+C` 停止订阅端（终端 B）
2. 再 `Ctrl+C` 停止发布端（终端 A）

---

## 7. 故障快速定位

1. **收不到图**：先看发布端 `状态` 日志是否在增长
2. **偶发一帧后卡死**：优先查 USB（线缆/接口/供电）
3. **`Couldn't resolve requests`**：流配置与设备模式不匹配，降分辨率/帧率
4. **窗口不显示**：检查图形环境（DISPLAY）或改无头模式落盘

---

## 8. 你当前项目建议

- 机器人实机默认参数建议：`1280x720@30`
- 确认彩色流支持后再启用真 RGB；否则用红外伪 RGB 采集
- 保留自动恢复，但限制重启频率（已在脚本内处理）

---

## 9. 机器人开机自启动（仅发布端，无图像窗口）

工程里已提供模板：
- 双相机启动脚本：[scripts/start_publishers_dual.sh](scripts/start_publishers_dual.sh)
- 延迟 10 秒版本：[systemd/realsense_publisher_delayed.service](systemd/realsense_publisher_delayed.service)

默认已经设置 `show_preview:=false`（无窗口运行）。

### 安装“开机延迟 10 秒再启动”版本（推荐机器人）

1. 复制延迟版服务文件：
  - `sudo cp ~/realsense_camera/systemd/realsense_publisher_delayed.service .`
2. 重载 systemd：
  - `sudo systemctl daemon-reload`
3. 启用延迟版：
  - `sudo systemctl enable realsense_publisher_delayed.service`
4. 立即启动延迟版：
  - `sudo systemctl start realsense_publisher_delayed.service`

### 查看状态与日志

- 延迟版状态：`sudo systemctl status realsense_publisher_delayed.service`
- 延迟版日志：`journalctl -u realsense_publisher_delayed.service -f`

### 常用维护

- 重启：`sudo systemctl restart realsense_publisher_delayed.service`
- 停止：`sudo systemctl stop realsense_publisher_delayed.service`
- 取消开机自启：`sudo systemctl disable realsense_publisher_delayed.service`

### 注意

1. 服务文件里的 `User=xlq` 要改成你的机器人实际用户名。
2. [scripts/start_publishers_dual.sh](scripts/start_publishers_dual.sh) 已默认尝试激活 conda 环境 `realsense-arm`；如果你的环境名不同，设置环境变量 `CONDA_ENV_NAME` 或修改脚本。
3. 如果你不使用 conda，脚本会自动回退到 `/usr/bin/python3`。
4. 确保 ROS2 环境路径正确（默认是 `/opt/ros/humble/setup.bash`）。

---

## 10. 开机自启动检查清单（推荐按顺序）

### A. 服务文件是否已安装到系统目录

```bash
ls -l /etc/systemd/system/realsense_publisher*.service
```

期望：能看到你要使用的服务文件（普通版或 delayed 版）。

### B. systemd 是否已重载配置

```bash
sudo systemctl daemon-reload
```

### C. 是否只启用了一个服务

```bash
systemctl is-enabled realsense_publisher_delayed.service || true
```

期望：只启用一个（推荐 delayed 版）。

### D. 当前服务实际加载内容是否正确

```bash
systemctl cat realsense_publisher_delayed.service
```

重点核对：
- `User=agi`
- `WorkingDirectory=/agibot/data/home/agi/realsense_camera`
- `ExecStart=/agibot/data/home/agi/realsense_camera/scripts/start_publishers_dual.sh`

### E. 启动脚本是否可执行

```bash
ls -l /agibot/data/home/agi/realsense_camera/scripts/start_publishers_dual.sh
```

期望：包含可执行位（如 `-rwx...`）。

### F. 手工启动服务是否成功

```bash
sudo systemctl start realsense_publisher_delayed.service
sudo systemctl status realsense_publisher_delayed.service --no-pager
```

期望：状态为 `active (running)`。

### G. 查看本次启动日志

```bash
journalctl -u realsense_publisher_delayed.service -b -e --no-pager
```

关注关键错误：
- 找不到脚本/路径错误
- conda 环境激活失败
- ROS2 `setup.bash` 路径错误

### H. 重启后验证（最终验收）

```bash
sudo reboot
# 重启后
systemctl status realsense_publisher_delayed.service --no-pager
journalctl -u realsense_publisher_delayed.service -b --no-pager | tail -n 80
```

期望：开机后自动 `active (running)`，并有发布端状态日志。

python3 realsense_subscriber.py --ros-args   -p right_rgb_topic:=/right/rgb/image_raw   -p right_depth_topic:=/right/depth/image_raw   -p left_rgb_topic:=/left/rgb/image_raw   -p left_depth_topic:=/left/depth/image_raw   -p show_preview:=true
