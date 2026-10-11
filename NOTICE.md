# 来源与再分发说明

本仓库是**内部部署用的适配与文档集合**，不含上游产品本体（`app/`、`runtime/node/`）与任何会话数据。

- 上游 **DSH-Portable 0.8.10**（内置 DSH 内核 `0.2.0-rc.2`）及其组件版权归各自作者，许可见 `licenses/`。
- 第三方插件（`container/plugin-tarballs/` 内各 `.tgz`）版权归各自作者，本仓库仅作**离线安装源**随内部交付分发。
- 本仓库自己的脚本与文档（`container/*.sh`、`launcher/*.mjs`、`dsh-shutup/`、`docs/`）为内部改动，**私有仓库、不对外发布**。

改动原则：只做"内网 LAN 共享 + 完全离线"所需的适配（围栏开关、离线短路、UI 冲突、中文化），
每一条补丁在 `container/apply-local-patches.sh` 里都写明了现象、根因与证据。
