# Cross-platform Proxy

## 功能

根据当前操作系统和桌面环境的系统代理状态同步 Shell 代理环境变量，并支持手动开启、关闭和查看代理状态。

## 平台与依赖

- Linux
- macOS
- Bash
- `gsettings`（自动读取 GNOME 系统代理时需要）
- `kreadconfig5` 或 `kreadconfig6`（自动读取 KDE Plasma 代理时需要）
- macOS 自带的 `scutil`（自动读取 macOS 系统代理时需要）

## 使用方式

将脚本加载到当前 Shell：

```bash
source proxy.sh
```

支持以下命令：

```bash
proxy
proxy help
proxy set-env [host] [port] [noproxy]
proxy unset-env
proxy <host> [port] [noproxy]
proxy_on [host] [port] [noproxy]
proxy_off
proxy_status
proxy_desktop
```

`proxy help` 查看脚本内建帮助。`proxy set-env` 仅用于 Linux，会通过 `sudo` 申请 root 权限，把代理变量写入 `/etc/environment`；三个参数均有默认值，不传即用 `127.0.0.1:7890`（no_proxy 为 `localhost,127.0.0.1,::1,.local,.lan,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12`）。写入完成后会询问是否重启使变量生效。`proxy unset-env` 用于清除 `/etc/environment` 中由该命令写入的代理变量，保留其它配置。

默认代理配置：

```text
地址：127.0.0.1
端口：7890
不代理：localhost,127.0.0.1,::1,.local,.lan,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12
```

无参数执行 `proxy` 时，脚本会先检测当前系统：

- Linux：如果 `/etc/environment` 已配置非空的 `http_proxy`、`https_proxy`、`all_proxy`、`HTTP_PROXY`、`HTTPS_PROXY` 或 `ALL_PROXY`，脚本会输出提示并直接返回，不读取桌面环境，也不覆盖当前 Shell 的代理变量。
- macOS：读取 `scutil --proxy` 的系统代理配置。
- GNOME：读取 `gsettings` 中的 `org.gnome.system.proxy` 配置。
- KDE Plasma：读取 `~/.config/kioslaverc`，支持 `kreadconfig5` 或 `kreadconfig6`。
- Xfce：没有统一的系统代理配置，优先复用当前 Shell 已有的代理变量；否则使用 `proxy_on` 手动设置。

可以使用 `proxy_desktop` 查看平台与桌面环境检测结果。

## 注意事项

- 脚本需要在当前 Shell 中 `source`，直接执行脚本不会修改当前 Shell 的环境变量。
- 脚本默认使用 HTTP 代理处理 `HTTP_PROXY`/`HTTPS_PROXY`，使用 SOCKS5 代理处理 `ALL_PROXY`。
- Linux 下 `/etc/environment` 优先于桌面环境代理设置；检测到其中已有代理配置时，`proxy` 不会调用 `proxy_off` 清理现有代理变量。
- `/etc/environment` 中的空值、注释行以及未匹配的变量不会触发跳过逻辑；值两侧的单引号或双引号会被忽略。
- `proxy set-env` 会替换 `/etc/environment` 中已有的代理变量行，并保留其他配置；写入前可能需要输入当前用户密码。
- `proxy set-env` 写入成功后只是修改系统级环境变量文件，不会自动修改当前 Shell；按提示选择重启，或重新登录后再使用。
- `proxy set-env` 的重启选项会执行 `sudo reboot`，确认前请保存其他工作。
- `read -p` 已改用 bash/zsh 通用的 `read -r "var?prompt"` 写法，当前 Shell 为 zsh 时不会再出现 `no coprocess` 报错。
- `proxy unset-env` 会移除 `/etc/environment` 中全部代理变量行（`http_proxy`/`https_proxy`/`all_proxy` 及大写与 `no_proxy`），其它配置行保留。
- GNOME 的 PAC（自动代理）模式不会被转换为 Shell 代理变量。
