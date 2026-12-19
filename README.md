# TY Gateway Releases

仅供已登记的 ARM64 OEC 设备使用。仓库分发安装向导、版本清单和发布附件。

## 一键安装与维护

在可信的 Armbian 终端运行下列命令。

```bash
curl -fsSL https://raw.githubusercontent.com/tikkacn/TY-Gateway-Releases/main/install | sudo bash
```

新机核对 SN 和 MAC，确认后再选择软件版本与 DAE。第一步输入 `m` 只安装维护菜单。后续运行 `oec`。历史安装包请通过向导安装。确认设备 MAC 唯一并已预登记，联网后可能自动激活。

v1.0.0 为正式版。v1.0.1 Preview 含试用功能，需要在向导中主动选择。正式与预览升级通道另由签名清单指定。
