#!/usr/bin/env bash

# zshrc 初始化脚本：写入 Linux 版 ~/.zshrc 并将 zsh 设为默认 Shell
#
# 用法：
#   ./setup-zshrc.sh    初始化 ~/.zshrc
#   ./setup-zshrc.sh -h 查看帮助
#
# 被 source 时仅提供函数，不执行 main。

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

# --- scripts-toolbox 自动脚本同步 ---

# 仓库根目录：scripts/linux/manual/system-init/../.. 向上 4 层
# 也可通过 SCRIPTS_TOOLBOX_DIR 覆盖，便于从其他位置运行。
scripts_toolbox_root() {
    if [[ -n "${SCRIPTS_TOOLBOX_DIR:-}" ]]; then
        printf '%s\n' "$SCRIPTS_TOOLBOX_DIR"
        return 0
    fi
    (cd "$SCRIPT_DIR/../../../.." && pwd)
}

install_scripts_toolbox() {
    local repo_root
    repo_root=$(scripts_toolbox_root)

    local source_auto="$repo_root/scripts/cross-platform/auto"
    if [[ ! -d "$source_auto" ]]; then
        warn "未找到待复制的自动脚本目录: $source_auto"
        return 1
    fi

    local target="$HOME/.scripts-toolbox"
    local backup=""
    if [[ -e "$target" ]]; then
        backup="${target}.backup.$(date +%Y%m%d%H%M%S)"
        warn "已存在 $target，备份到 $backup"
        mv "$target" "$backup" || return 1
    fi

    mkdir -p "$(dirname "$target")"
    if ! cp -R "$source_auto" "$target"; then
        [[ -n "$backup" && -e "$backup" ]] && mv "$backup" "$target"
        return 1
    fi

    chmod +x "$target" 2>/dev/null || true
    info "scripts-toolbox auto 脚本已复制到 $target"
    if [[ -n "$backup" ]]; then
        info "旧目录备份在 $backup，确认无问题后可删除"
    fi
}

# 主入口 system-init.sh 的任务名是 scripts_toolbox，这里提供对应 init_* 函数
init_scripts_toolbox() {
    install_scripts_toolbox
}

# --- zshrc 初始化 ---

# 写入 Linux 版 ~/.zshrc（参考个人配置模板，去掉 macOS 专属内容）
init_zshrc() {
    local zshrc="$HOME/.zshrc"

    if [[ -f "$zshrc" ]]; then
        local backup="$zshrc.backup.$(date +%Y%m%d%H%M%S)"
        warn "已存在 ~/.zshrc，备份到 $backup"
        cp "$zshrc" "$backup"
    fi

    info "写入 ~/.zshrc ..."
    # ohmyzsh 可能在用户目录，也可能由发行版系统包提供（如 /usr/share/oh-my-zsh）
    local omz_root
    omz_root=$(ohmyzsh_root)
    # zshrc 里用的路径：检测到就用实际路径，没检测到就写默认用户目录
    local omz_path="${omz_root:-$HOME/.oh-my-zsh}"

    cat > "$zshrc" <<'EOF'
# ~/.zshrc — 由 system-init.sh 生成

# 确保 ~/.local/bin 在 PATH 中（必须在 omz 加载之前，
# 否则 zoxide/uv/fnm 等装在 ~/.local/bin 的工具不会被 omz 插件识别）
export PATH="$HOME/.local/bin:$PATH"

# omz 配置加载
export ZSH="__OMZ_ROOT__"
ZSH_THEME="robbyrussell"
plugins=(git zoxide uv rsync sudo zsh-autosuggestions zsh-completions zsh-syntax-highlighting)
source $ZSH/oh-my-zsh.sh

# fnm
command -v fnm >/dev/null 2>&1 && eval "$(fnm env --use-on-cd --shell zsh)"

# direnv（可选安装）
command -v direnv >/dev/null 2>&1 && eval "$(direnv hook zsh)"

# 自动加载 scripts-toolbox 复制到固定目录的跨平台脚本（递归，跳过 manual/ 与加载器自身）
# 初始化脚本会把仓库的 scripts/cross-platform/auto 复制到 ~/.scripts-toolbox
if [[ -d "$HOME/.scripts-toolbox" ]]; then
    for _my_script in "$HOME/.scripts-toolbox"/**/*.{sh,zsh}(N); do
        case "$_my_script" in
            */manual/*) continue ;;
            */load-my-scripts.*) continue ;;
        esac
        [[ -f "$_my_script" ]] || continue
        source "$_my_script"
    done
    unset _my_script
fi

# fzf
command -v fzf >/dev/null 2>&1 && source <(fzf --zsh)

# starship
command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"

# mise
command -v mise >/dev/null 2>&1 && eval "$(mise activate zsh)"
EOF

    # 用实际检测到的 OMZ 路径替换占位符
    sed -i "s|__OMZ_ROOT__|$omz_path|" "$zshrc"

    # zsh 插件通过 omz custom plugins 目录加载，无需额外 source；
    # 这里仅提示需要哪些插件（插件目录跟随 OMZ 实际位置）
    if [[ -n "$omz_root" ]]; then
        local plugin dest
        for plugin in zsh-autosuggestions zsh-completions zsh-syntax-highlighting; do
            dest="$omz_root/custom/plugins/$plugin"
            if [[ ! -d "$dest" ]]; then
                warn "缺少 zsh 插件 $plugin，请通过 install-software.sh 安装后重跑"
            fi
        done
    else
        warn "未检测到 ohmyzsh，请先通过 install-software.sh 安装 ohmyzsh"
    fi

    # 设置 zsh 为默认 Shell
    if [[ "${SHELL:-}" != "$(command -v zsh)" ]]; then
        if ! command -v zsh >/dev/null 2>&1; then
            warn "未检测到 zsh，跳过设置默认 Shell"
            return 0
        fi
        info "设置 zsh 为默认 Shell ..."
        if ! grep -qx "$(command -v zsh)" /etc/shells; then
            echo "$(command -v zsh)" | sudo tee -a /etc/shells >/dev/null
        fi
        chsh -s "$(command -v zsh)" || warn "chsh 失败，请手动执行: chsh -s \$(which zsh)"
    else
        info "默认 Shell 已是 zsh"
    fi

    info "~/.zshrc 初始化完成"
}

# ============ 入口 ============

usage() {
    cat <<EOF
zshrc 初始化脚本

用法: $0

写入 Linux 版 ~/.zshrc（已有文件先备份），并将 zsh 设为默认 Shell。
依赖 ohmyzsh 和三个 zsh 插件（可通过 install-software.sh 安装）。
EOF
}

run_setup_zshrc() {
    check_not_sudo
    check_sudo
    init_zshrc
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-}" in
        -h|--help)
            usage
            ;;
        "")
            run_setup_zshrc
            ;;
        *)
            error "未知参数: $1"
            usage
            exit 1
            ;;
    esac
fi
