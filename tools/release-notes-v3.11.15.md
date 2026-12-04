## PC-Optimizer v3.11.15

- **桌面快捷方式可直接锁定启动模式**：
  - 新增「老电脑优化工具-极简菜单」快捷方式（安装器 `-Simple` 开关可选创建），双击直达极简菜单。
  - `Start.bat` 提权重启改为透传 `%*`，`Start.bat -Simple` / `-Advanced` 可直接锁定菜单模式。
  - README 早已承诺的「快捷方式/命令行锁死模式」至此兑现。
- **文档瑕疵修复**：README / HANDOFF 共 4 处 bell 字符误入 `assets` 已修正。
- **回归验证**：快捷方式组 12/12、Start.bat 透传组 2/2、编码卫生与语法解析全部通过；CI `validate` 通过。
