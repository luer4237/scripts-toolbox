#!/usr/bin/env bash

# 系统设置脚本：系统语言、家目录英文目录、输入法、sudo 代理
#
# 用法：
#   ./setup-system.sh                    交互式选择要执行的任务
#   ./setup-system.sh locale home_dirs   直接执行指定任务
#   ./setup-system.sh locale,home_dirs   同上，支持逗号分隔
#   ./setup-system.sh --list             列出所有任务
#   ./setup-system.sh -h                 查看帮助
#
# 被 source 时仅提供函数和数据，不执行 main。

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

# ============ 任务定义 ============

SYSTEM_TASKS=(
    "locale" "home_dirs" "input_method" "sudo_proxy"
)

declare -A SYSTEM_TASK_DESC=(
    [locale]="系统语言设置为中文（zh_CN.UTF-8）"
    [home_dirs]="家目录下载等目录名设为英文"
    [input_method]="中文输入法（fcitx5 + Rime 雾凇拼音）"
    [sudo_proxy]="配置 sudo 自动继承代理环境变量"
)

# --- sudo 代理继承 ---

init_sudo_proxy() {
    info "配置 sudo 自动继承代理环境变量"

    if [[ "$(_platform_name 2>/dev/null || echo Linux)" != "Linux" ]]; then
        warn "当前不是 Linux 系统，跳过 sudo 代理配置"
        return 0
    fi

    command -v sudo >/dev/null 2>&1 || {
        warn "未检测到 sudo，跳过 sudo 代理配置"
        return 0
    }

    if [[ -z "${http_proxy:-}" && -z "${https_proxy:-}" && \
          -z "${HTTP_PROXY:-}" && -z "${HTTPS_PROXY:-}" && \
          -z "${all_proxy:-}" && -z "${ALL_PROXY:-}" ]]; then
        warn "当前环境未检测到代理变量，仍会写入 sudo 保留配置（运行时有代理才会生效）"
    fi

    configure_sudo_proxy
}

# --- 系统语言 ---

init_locale() {
    info "设置系统语言为中文（zh_CN.UTF-8）"

    case "$PKG_MANAGER" in
        apt)
            # 确保中文 locale 已生成
            if ! locale -a 2>/dev/null | grep -qi "zh_CN.utf8\|zh_CN.UTF-8"; then
                info "生成 zh_CN.UTF-8 locale ..."
                if [[ -f /etc/locale.gen ]]; then
                    sudo sed -i 's/^# *zh_CN.UTF-8/zh_CN.UTF-8/' /etc/locale.gen
                    sudo locale-gen zh_CN.UTF-8
                else
                    sudo locale-gen zh_CN.UTF-8
                fi
            fi
            ;;
        pacman)
            if ! locale -a 2>/dev/null | grep -qi "zh_CN.utf8\|zh_CN.UTF-8"; then
                info "生成 zh_CN.UTF-8 locale ..."
                sudo sed -i 's/^#zh_CN.UTF-8/zh_CN.UTF-8/' /etc/locale.gen
                sudo locale-gen
            fi
            ;;
        dnf|zypper)
            if ! locale -a 2>/dev/null | grep -qi "zh_CN.utf8\|zh_CN.UTF-8"; then
                info "安装中文 locale 包 ..."
                case "$PKG_MANAGER" in
                    dnf)  sudo dnf install -y glibc-langpack-zh ;;
                    zypper) sudo zypper install -y glibc-locale ;;
                esac
            fi
            ;;
    esac

    # 设置系统 locale；LANGUAGE 让 KDE/Qt 的界面翻译按中文显示（它们优先读 LANGUAGE）
    local locale_file="/etc/locale.conf"
    [[ "$PKG_MANAGER" == "apt" ]] && locale_file="/etc/default/locale"

    if ! sudo localectl set-locale LANG=zh_CN.UTF-8 LANGUAGE=zh_CN:zh 2>/dev/null; then
        warn "localectl 设置失败，尝试直接写入 $locale_file"
        {
            echo "LANG=zh_CN.UTF-8"
            echo "LANGUAGE=zh_CN:zh"
        } | sudo tee "$locale_file" >/dev/null
    fi
    # 部分系统的 localectl 只接受 LANG，这里补写 LANGUAGE
    if ! grep -q '^LANGUAGE=' "$locale_file" 2>/dev/null; then
        echo "LANGUAGE=zh_CN:zh" | sudo tee -a "$locale_file" >/dev/null
    fi

    # 用户级 locale 也设置一下
    if [[ -f "$HOME/.config/locale.conf" ]]; then
        {
            echo "LANG=zh_CN.UTF-8"
            echo "LANGUAGE=zh_CN:zh"
        } > "$HOME/.config/locale.conf"
    fi

    # 中文 locale 必须配中文字体，否则界面中文显示为方框
    info "确保中文字体（CJK）已安装 ..."
    case "$PKG_MANAGER" in
        apt)     pkg_install fonts-noto-cjk ;;
        pacman)  pkg_install noto-fonts-cjk ;;
        dnf)     pkg_install google-noto-sans-cjk-fonts ;;
        zypper)  pkg_install noto-fonts-cjk ;;
    esac

    info "系统语言已设置为 zh_CN.UTF-8（含 LANGUAGE 与中文字体）"
    warn "请重新登录使 locale 与字体设置生效"
}

# --- 家目录英文目录 ---

init_home_dirs() {
    info "设置家目录下下载等目录为英文名"

    # 检查 xdg-user-dirs-update 是否可用
    if ! command -v xdg-user-dirs-update >/dev/null 2>&1; then
        pkg_install xdg-user-dirs
    fi

    # 常见中文目录名 -> 英文名映射
    declare -a dir_from=("下载" "桌面" "文档" "图片" "音乐" "视频" "公共" "模板")
    declare -a dir_to=("Downloads" "Desktop" "Documents" "Pictures" "Music" "Videos" "Public" "Templates")

    # 重命名现有中文目录
    for i in "${!dir_from[@]}"; do
        local from="${dir_from[$i]}" to="${dir_to[$i]}"
        if [[ -d "$HOME/$from" && ! -d "$HOME/$to" ]]; then
            mv "$HOME/$from" "$HOME/$to"
            info "重命名: ~/$from -> ~/$to"
        elif [[ -d "$HOME/$from" && -d "$HOME/$to" ]]; then
            warn "~/$from 和 ~/$to 都存在，保留 ~/$to，手动迁移 ~/$from 的内容"
        fi
    done

    # 更新 user-dirs 配置为英文
    local user_dirs_conf="$HOME/.config/user-dirs.dirs"
    mkdir -p "$HOME/.config"

    cat > "$user_dirs_conf" <<'EOF'
# 英文目录名配置
XDG_DESKTOP_DIR="$HOME/Desktop"
XDG_DOWNLOAD_DIR="$HOME/Downloads"
XDG_TEMPLATES_DIR="$HOME/Templates"
XDG_PUBLICSHARE_DIR="$HOME/Public"
XDG_DOCUMENTS_DIR="$HOME/Documents"
XDG_MUSIC_DIR="$HOME/Music"
XDG_PICTURES_DIR="$HOME/Pictures"
XDG_VIDEOS_DIR="$HOME/Videos"
EOF

    # 禁用自动重命名（防止重启后恢复为中文）
    # 值需与系统 locale 一致，否则 xdg-user-dirs-update 会因语言变更而重新创建目录
    local user_dirs_locale="$HOME/.config/user-dirs.locale"
    echo "zh_CN.UTF-8" > "$user_dirs_locale" 2>/dev/null || true

    # 确保英文目录存在，防止应用因目录缺失而回退创建
    mkdir -p "$HOME/Desktop" "$HOME/Downloads" "$HOME/Templates" "$HOME/Public" \
             "$HOME/Documents" "$HOME/Music" "$HOME/Pictures" "$HOME/Videos"

    info "家目录已设置为英文名"
    info "配置文件: $user_dirs_conf"
}

# --- 中文输入法（fcitx5 + Rime 雾凇拼音） ---

# 判断当前是否为 KDE Wayland 会话。
# 从 SSH 运行时读不到会话环境变量，因此同时检查实际运行的合成器进程。
is_kde_wayland_session() {
    local desktop="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-}}"
    local session="${XDG_SESSION_TYPE:-}"

    if [[ "$desktop" == *KDE* || "$desktop" == *Plasma* ]]; then
        [[ "$session" == "wayland" || -n "${WAYLAND_DISPLAY:-}" ]] && return 0
        [[ "$session" == "x11" ]] && return 1
    fi
    # SSH 无会话变量时，用 Wayland 合成器进程判断
    pgrep -x kwin_wayland >/dev/null 2>&1 && return 0
    return 1
}

init_input_method() {
    info "安装中文输入法：fcitx5 + Rime（雾凇拼音）"

    if ! has_desktop_session; then
        warn "未检测到图形桌面环境，跳过输入法安装（无桌面时安装 fcitx5 没有实际作用）"
        return 0
    fi

    # 1. 安装 fcitx5 框架与 Rime 插件
    case "$PKG_MANAGER" in
        apt)
            # librime-bin 提供 rime_deployer，用于预构建词库
            pkg_install fcitx5 fcitx5-rime librime-bin
            # Debian 系设置用户默认输入法框架（写 ~/.xinputrc）
            if command -v im-config >/dev/null 2>&1; then
                im-config -n fcitx5
            fi
            ;;
        dnf|zypper)
            pkg_install fcitx5 fcitx5-rime fcitx5-configtool
            ;;
        pacman)
            pkg_install fcitx5 fcitx5-rime fcitx5-configtool
            ;;
    esac

    # 2. 安装雾凇拼音（rime-ice）配置到 Rime 用户目录
    local rime_dir="$HOME/.local/share/fcitx5/rime"
    if [[ -d "$rime_dir" ]]; then
        local backup="$rime_dir.backup.$(date +%Y%m%d%H%M%S)"
        warn "已存在 Rime 用户目录，备份到 $backup"
        mv "$rime_dir" "$backup"
    fi
    mkdir -p "$rime_dir"

    info "下载雾凇拼音（rime-ice）..."
    local tmp_dir
    tmp_dir=$(mktemp -d)
    TMP_DIRS_TO_CLEAN+=("$tmp_dir")

    # 先尝试 GitHub tarball（比 git clone 快），失败回退到 ghproxy 镜像
    local tarball_url="https://codeload.github.com/iDvel/rime-ice/tar.gz/refs/heads/main"
    local mirror_url="https://mirror.ghproxy.com/$tarball_url"

    if ! curl -fsSL -m 120 -o "$tmp_dir/rime-ice.tar.gz" "$tarball_url" && \
       ! curl -fsSL -m 120 -o "$tmp_dir/rime-ice.tar.gz" "$mirror_url"; then
        error "下载 rime-ice 失败（GitHub 与镜像均不可达）"
        return 1
    fi

    tar -xzf "$tmp_dir/rime-ice.tar.gz" -C "$tmp_dir"
    # 目录名是 rime-ice-main（GitHub tarball 规则）
    cp -r "$tmp_dir/rime-ice-main/." "$rime_dir/"
    info "雾凇拼音配置已安装到 $rime_dir"

    # 3. 输入法环境变量：
    # KDE Wayland 下由 KWin 启动 Fcitx 并使用 Wayland 输入法前端，
    # 再写 XIM 环境变量会与之重复，触发 Fcitx 的 Wayland 诊断提示。
    # 其它桌面/X11 会话则仍需要这些变量。
    if is_kde_wayland_session; then
        info "检测到 KDE/Wayland 会话，跳过 X11 输入法环境变量"
        info "请在 系统设置 → 虚拟键盘 中选择 Fcitx 5 并重新登录"
        warn "若之前写过 input-method.conf / .xprofile 中的输入法变量，请删除以免重复"
    else
        local env_dir="$HOME/.config/environment.d"
        mkdir -p "$env_dir"
        cat > "$env_dir/input-method.conf" <<'EOF'
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
SDL_IM_MODULE=fcitx
EOF

        # X11 会话兜底（部分显示管理器不读 environment.d）
        local xprofile="$HOME/.xprofile"
        if ! grep -q "XMODIFIERS=@im=fcitx" "$xprofile" 2>/dev/null; then
            cat >> "$xprofile" <<'EOF'

# fcitx5 输入法环境变量
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
EOF
        fi
    fi

    info "输入法安装完成"

    # 4. 预构建词库：确保部署基于雾凇配置（否则 Rime 会用默认的朙月拼音方案），
    #    同时免去首次启动时等待词库编译
    if command -v rime_deployer >/dev/null 2>&1; then
        info "预构建 Rime 词库（雾凇词库较大，可能需要一两分钟）..."
        rime_deployer --build "$rime_dir" /usr/share/rime-data >/dev/null 2>&1 || \
            warn "预构建失败，首次启动时 Rime 会自动部署"
    fi

    # 5. fcitx5 正在运行时，旧的部署缓存会让配置不生效（显示为默认的朙月拼音）
    if pgrep -x fcitx5 >/dev/null 2>&1; then
        warn "fcitx5 正在运行，雾凇拼音需重新部署后生效："
        warn "  rm -rf $rime_dir/build && pkill fcitx5 && fcitx5 -d"
        warn "  或在托盘 Rime 图标右键选择“部署”"
    else
        info "请注销并重新登录，fcitx5 会自动启动并加载雾凇拼音"
    fi
    info "图形配置工具: fcitx5-configurator（或 fcitx5-configtool）"
}

# ============ 入口 ============

run_system_task() {
    local task="$1"
    run_init_task_core "$task" "系统设置: ${SYSTEM_TASK_DESC[$task]:-$task}"
}

list_system_tasks() {
    printf '\n%b系统设置任务：%b\n' "$BOLD" "$NC"
    local task
    for task in "${SYSTEM_TASKS[@]}"; do
        printf '  %s%s%s (%s)\n' "$CYAN" "$task" "$NC" "${SYSTEM_TASK_DESC[$task]:-}"
    done
    printf '\n'
}

usage() {
    cat <<EOF
系统设置脚本

用法: $0 [任务 ...]

不带参数时进入交互式菜单；带任务名参数时直接执行（支持逗号或空格分隔）。

可用任务:
  locale        系统语言设置为中文（zh_CN.UTF-8）
  home_dirs     家目录下载等目录名设为英文
  input_method  中文输入法（fcitx5 + Rime 雾凇拼音）
  sudo_proxy    配置 sudo 自动继承代理环境变量

示例:
  $0                   交互式选择
  $0 locale home_dirs  直接执行指定任务
  $0 --list            列出所有任务
EOF
}

run_setup_system() {
    local tasks=()

    if (( $# > 0 )); then
        parse_item_args "$@"
        tasks=("${PARSED_ITEMS[@]}")
    else
        mapfile -t tasks < <(show_checkbox "选择系统设置任务（默认全部选中）" "default" SYSTEM_TASK_DESC "${SYSTEM_TASKS[@]}")
    fi

    if [[ ${#tasks[@]} -eq 0 ]]; then
        info "未选择任何任务"
        return 0
    fi

    init_environment
    check_sudo

    local task
    for task in "${tasks[@]}"; do
        run_system_task "$task"
    done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-}" in
        -h|--help)
            usage
            ;;
        --list)
            list_system_tasks
            ;;
        "")
            run_setup_system
            ;;
        *)
            run_setup_system "$@"
            ;;
    esac
fi
