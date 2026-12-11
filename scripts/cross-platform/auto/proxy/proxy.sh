#!/usr/bin/env bash

# Cross-platform Proxy Manager
#
# proxy
#   根据当前操作系统和桌面环境的系统代理状态自动同步到当前 shell
#   Linux 下若 /etc/environment 已配置代理，则跳过同步
#
# proxy help
#   查看使用说明
#
# proxy set-env [host] [port] [noproxy]
#   (Linux) 写入 /etc/environment 系统级代理，自动申请 root 权限
#   参数均有默认值（host=127.0.0.1 port=7890 noproxy=localhost,127.0.0.1,::1,.local,.lan,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12）
#
# proxy unset-env
#   (Linux) 清除 /etc/environment 中的系统级代理配置
#
# proxy <host> [port] [noproxy]
#   手动设置代理
#
# proxy_on [host] [port] [noproxy]
#   设置代理
#
# proxy_off
#   清除代理
#
# proxy_status
#   查看当前 shell 代理


# ==========================================
# Default Config
# ==========================================

PROXY_HOST="127.0.0.1"
PROXY_PORT="7890"
PROXY_NOPROXY="localhost,127.0.0.1,::1,.local,.lan,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12"


# ==========================================
# Detect Platform and Desktop
# ==========================================
#
# 支持检测以下平台和桌面环境：
#
#   macOS、GNOME、KDE Plasma、Xfce
#
# ==========================================

_platform_name() {
    case "$(uname -s 2>/dev/null)" in
        Darwin) echo "macOS" ;;
        Linux) echo "Linux" ;;
        *) echo "Unknown" ;;
    esac
}


_desktop_name() {
    if [[ "$(_platform_name)" == "macOS" ]]; then
        echo "macOS"
        return
    fi

    local desktop="${XDG_CURRENT_DESKTOP:-${XDG_SESSION_DESKTOP:-${DESKTOP_SESSION:-}}}"
    desktop=$(printf '%s' "$desktop" | tr '[:upper:]' '[:lower:]')

    case "$desktop" in
        *gnome*|*unity*|*cinnamon*) echo "GNOME" ;;
        *kde*|*plasma*) echo "KDE Plasma" ;;
        *xfce*) echo "Xfce" ;;
        *) echo "Unknown" ;;
    esac
}


proxy_desktop() {
    echo "平台: $(_platform_name)"
    echo "桌面环境: $(_desktop_name)"
}


# ==========================================
# Get Linux Desktop Proxy
# ==========================================
#
# Linux 下 /etc/environment 的代理配置优先级高于桌面环境。
# 如果其中已设置 http_proxy/https_proxy/all_proxy 或对应的大写变量，
# proxy 不再读取桌面代理并覆盖当前 Shell。
#
# 根据平台和桌面环境读取代理：
#
#   macOS      -> scutil --proxy
#   GNOME      -> gsettings
#   KDE Plasma -> kreadconfig5 或 kreadconfig6
#   Xfce       -> 当前 shell 中已有的代理变量
#
# Xfce 没有统一的系统代理配置存储，因此建议使用 proxy_on 手动设置。
#
# GNOME:
#   org.gnome.system.proxy mode = none | manual | auto
#
# manual 模式读取 HTTP/HTTPS/SOCKS 代理；auto 模式使用 PAC 地址，
# 但不会尝试将 PAC 脚本转换成 HTTP_PROXY 环境变量。
#
# return 0
#   检测到可用于 shell 的系统代理
#
# return 1
#   未启用代理或无法读取桌面代理
#
# ==========================================

_macos_proxy() {
    command -v scutil >/dev/null 2>&1 || return 1

    local proxy_info
    proxy_info=$(scutil --proxy 2>/dev/null) || return 1

    local http_enabled https_enabled socks_enabled
    http_enabled=$(awk '/^[[:space:]]*HTTPEnable[[:space:]]*:/ {print $3}' <<< "$proxy_info")
    https_enabled=$(awk '/^[[:space:]]*HTTPSEnable[[:space:]]*:/ {print $3}' <<< "$proxy_info")
    socks_enabled=$(awk '/^[[:space:]]*SOCKSEnable[[:space:]]*:/ {print $3}' <<< "$proxy_info")

    if [[ "$http_enabled" != "1" && "$https_enabled" != "1" && "$socks_enabled" != "1" ]]; then
        return 1
    fi

    local host="" port=""
    if [[ "$http_enabled" == "1" ]]; then
        host=$(awk '/^[[:space:]]*HTTPProxy[[:space:]]*:/ {print $3}' <<< "$proxy_info")
        port=$(awk '/^[[:space:]]*HTTPPort[[:space:]]*:/ {print $3}' <<< "$proxy_info")
    elif [[ "$https_enabled" == "1" ]]; then
        host=$(awk '/^[[:space:]]*HTTPSProxy[[:space:]]*:/ {print $3}' <<< "$proxy_info")
        port=$(awk '/^[[:space:]]*HTTPSPort[[:space:]]*:/ {print $3}' <<< "$proxy_info")
    elif [[ "$socks_enabled" == "1" ]]; then
        host=$(awk '/^[[:space:]]*SOCKSProxy[[:space:]]*:/ {print $3}' <<< "$proxy_info")
        port=$(awk '/^[[:space:]]*SOCKSPort[[:space:]]*:/ {print $3}' <<< "$proxy_info")
    fi

    [[ -n "$host" && -n "$port" ]] || return 1

    local noproxy
    noproxy=$(awk '
        /^[[:space:]]*ExceptionsList[[:space:]]*:/ { in_list=1; next }
        in_list && /^[[:space:]]*}/ { in_list=0; next }
        in_list && /^[[:space:]]*[0-9]+[[:space:]]*:/ {
            sub(/^[[:space:]]*[0-9]+[[:space:]]*:[[:space:]]*/, "")
            print
        }
    ' <<< "$proxy_info" | paste -sd ',' -)

    DESKTOP_PROXY_HOST="$host"
    DESKTOP_PROXY_PORT="$port"
    DESKTOP_PROXY_NOPROXY="${noproxy:-$PROXY_NOPROXY}"
    return 0
}


# ==========================================

_gnome_proxy() {
    command -v gsettings >/dev/null 2>&1 || return 1

    local mode
    mode=$(gsettings get org.gnome.system.proxy mode 2>/dev/null) || return 1
    mode=${mode#\'}
    mode=${mode%\'}

    [[ "$mode" == "manual" ]] || return 1

    local host=""
    local port=""
    local http_host http_port
    local https_host https_port
    local socks_host socks_port

    http_host=$(gsettings get org.gnome.system.proxy.http host 2>/dev/null)
    http_port=$(gsettings get org.gnome.system.proxy.http port 2>/dev/null)
    https_host=$(gsettings get org.gnome.system.proxy.https host 2>/dev/null)
    https_port=$(gsettings get org.gnome.system.proxy.https port 2>/dev/null)
    socks_host=$(gsettings get org.gnome.system.proxy.socks host 2>/dev/null)
    socks_port=$(gsettings get org.gnome.system.proxy.socks port 2>/dev/null)

    http_host=${http_host#\'}; http_host=${http_host%\'}
    http_port=${http_port//[^0-9]/}
    https_host=${https_host#\'}; https_host=${https_host%\'}
    https_port=${https_port//[^0-9]/}
    socks_host=${socks_host#\'}; socks_host=${socks_host%\'}
    socks_port=${socks_port//[^0-9]/}

    if [[ -n "$http_host" && -n "$http_port" ]]; then
        host="$http_host"
        port="$http_port"
    elif [[ -n "$https_host" && -n "$https_port" ]]; then
        host="$https_host"
        port="$https_port"
    elif [[ -n "$socks_host" && -n "$socks_port" ]]; then
        host="$socks_host"
        port="$socks_port"
    else
        return 1
    fi

    local noproxy
    noproxy=$(gsettings get org.gnome.system.proxy ignore-hosts 2>/dev/null)
    noproxy=${noproxy#\@as }
    noproxy=${noproxy#[}
    noproxy=${noproxy%]}
    noproxy=${noproxy//\'/}
    noproxy=${noproxy//,/,}
    noproxy=${noproxy// /}

    DESKTOP_PROXY_HOST="$host"
    DESKTOP_PROXY_PORT="$port"
    DESKTOP_PROXY_NOPROXY="${noproxy:-$PROXY_NOPROXY}"
    return 0
}


_kde_config_get() {
    local key="$1"
    local reader

    if command -v kreadconfig6 >/dev/null 2>&1; then
        reader=kreadconfig6
    elif command -v kreadconfig5 >/dev/null 2>&1; then
        reader=kreadconfig5
    else
        return 1
    fi

    "$reader" --file "$HOME/.config/kioslaverc" \
        --group "Proxy Settings" --key "$key" 2>/dev/null
}


_kde_proxy() {
    local proxy_type
    proxy_type=$(_kde_config_get ProxyType) || return 1

    # 0 = no proxy，1 = manual，2/3 = PAC/WPAD。
    [[ "$proxy_type" == "1" ]] || return 1

    local endpoint host port
    endpoint=$(_kde_config_get HTTPProxy)
    if [[ -z "$endpoint" ]]; then
        endpoint=$(_kde_config_get HTTPSProxy)
    fi
    if [[ -z "$endpoint" ]]; then
        endpoint=$(_kde_config_get SOCKSProxy)
    fi

    case "$endpoint" in
        *:*)
            host="${endpoint%:*}"
            port="${endpoint##*:}"
            ;;
        *) return 1 ;;
    esac
    [[ "$port" =~ ^[0-9]+$ ]] || return 1

    DESKTOP_PROXY_HOST="$host"
    DESKTOP_PROXY_PORT="$port"
    DESKTOP_PROXY_NOPROXY="$(_kde_config_get NoProxyFor)"
    DESKTOP_PROXY_NOPROXY="${DESKTOP_PROXY_NOPROXY:-$PROXY_NOPROXY}"
    return 0
}


_xfce_proxy() {
    # Xfce 没有统一的系统代理配置；如果当前 shell 已有代理，复用它。
    local endpoint="${http_proxy:-${HTTP_PROXY:-}}"
    local endpoint_without_scheme
    case "$endpoint" in
        http://*|https://*) endpoint_without_scheme="${endpoint#*://}" ;;
        *) return 1 ;;
    esac
    case "$endpoint_without_scheme" in
        *:*)
            DESKTOP_PROXY_HOST="${endpoint_without_scheme%:*}"
            DESKTOP_PROXY_PORT="${endpoint_without_scheme##*:}"
            ;;
        *) return 1 ;;
    esac
    [[ "${DESKTOP_PROXY_PORT}" =~ ^[0-9]+$ ]] || return 1
    DESKTOP_PROXY_NOPROXY="${no_proxy:-${NO_PROXY:-$PROXY_NOPROXY}}"
    return 0
}


_desktop_proxy() {
    case "$(_desktop_name)" in
        macOS) _macos_proxy ;;
        GNOME) _gnome_proxy ;;
        "KDE Plasma") _kde_proxy ;;
        Xfce) _xfce_proxy ;;
        *) return 1 ;;
    esac
}


_environment_proxy_file() {
    echo "/etc/environment"
}


_environment_proxy_configured() {
    [[ "$(_platform_name)" == "Linux" ]] || return 1

    local file
    file=$(_environment_proxy_file) || return 1
    [[ -r "$file" ]] || return 1

    local line value
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue

        case "$line" in
            http_proxy=*|https_proxy=*|all_proxy=*|HTTP_PROXY=*|HTTPS_PROXY=*|ALL_PROXY=*)
                value="${line#*=}"
                value="${value#"${value%%[![:space:]]*}"}"
                value="${value%"${value##*[![:space:]]}"}"

                # 去掉 /etc/environment 中常见的成对单引号或双引号。
                if [[ "$value" == \"*\" || "$value" == \'*\' ]]; then
                    value="${value:1:${#value}-2}"
                fi

                [[ -n "$value" ]] && return 0
                ;;
        esac
    done < "$file"

    return 1
}


# ==========================================
# Enable Proxy
# ==========================================

proxy_on() {
    local host="${1:-$PROXY_HOST}"
    local port="${2:-$PROXY_PORT}"
    local noproxy="${3:-$PROXY_NOPROXY}"
    local http="http://${host}:${port}"
    local socks="socks5://${host}:${port}"

    export http_proxy="$http"
    export https_proxy="$http"
    export HTTP_PROXY="$http"
    export HTTPS_PROXY="$http"
    export all_proxy="$socks"
    export ALL_PROXY="$socks"
    export no_proxy="$noproxy"
    export NO_PROXY="$noproxy"

    echo "🟢 代理已启用"
    echo ""
    echo "HTTP    : $http"
    echo "HTTPS   : $http"
    echo "SOCKS   : $socks"
    echo "NO_PROXY: $noproxy"
}


# ==========================================
# Disable Proxy
# ==========================================

proxy_off() {
    unset http_proxy https_proxy all_proxy
    unset HTTP_PROXY HTTPS_PROXY ALL_PROXY
    unset no_proxy NO_PROXY
    echo "🔴 代理已关闭"
}


# ==========================================
# Status
# ==========================================

proxy_status() {
    if [[ -n "${http_proxy:-}" || -n "${https_proxy:-}" || -n "${all_proxy:-}" ]]; then
        echo "🟢 代理已启用"
        echo ""
        echo "HTTP    : ${http_proxy:-}"
        echo "HTTPS   : ${https_proxy:-}"
        echo "SOCKS   : ${all_proxy:-}"
        echo "NO_PROXY: ${no_proxy:-}"
    else
        echo "🔴 代理未启用"
    fi
}


# ==========================================
# Help
# ==========================================

proxy_help() {
    cat <<'EOF'
Cross-platform Proxy Manager

用法:
  proxy                                  根据系统/桌面代理同步当前 Shell
  proxy help                             查看本帮助
  proxy set-env [host] [port] [noproxy]  (Linux) 写入 /etc/environment 系统级代理
  proxy unset-env                        (Linux) 清除 /etc/environment 中的系统代理
  proxy <host> [port] [noproxy]          手动设置当前 Shell 代理
  proxy_on [host] [port] [noproxy]       设置当前 Shell 代理
  proxy_off                              清除当前 Shell 代理
  proxy_status                           查看当前 Shell 代理
  proxy_desktop                          查看平台与桌面环境检测结果

默认配置:
  host    : 127.0.0.1
  port    : 7890
  noproxy : localhost,127.0.0.1,::1,.local,.lan,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12

说明:
  Linux 下如果 /etc/environment 已配置代理，proxy 会优先使用它并跳过桌面代理同步。
  proxy set-env 会修改 /etc/environment，并通过 sudo 自动申请 root 权限。
EOF
}


# ==========================================
# Linux System Environment Proxy
# ==========================================

_proxy_env_configure_file() {
    local file="$1"
    local host="$2"
    local port="$3"
    local noproxy="$4"
    local http="http://${host}:${port}"
    local socks="socks5://${host}:${port}"

    local -a kept=()
    local line key
    if [[ -f "$file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            key="${line%%=*}"
            key="${key#"${key%%[![:space:]]*}"}"
            key="${key%"${key##*[![:space:]]}"}"
            case "$key" in
                http_proxy|https_proxy|all_proxy|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|no_proxy|NO_PROXY)
                    [[ "$line" == *=* ]] && continue
                    ;;
            esac
            kept+=("$line")
        done < "$file"
    fi

    local tmp
    tmp="${file}.proxy.$$"
    : > "$tmp" || return 1
    {
        if ((${#kept[@]} > 0)); then
            printf '%s\n' "${kept[@]}"
        fi
        printf 'http_proxy="%s"\n' "$http"
        printf 'https_proxy="%s"\n' "$http"
        printf 'HTTP_PROXY="%s"\n' "$http"
        printf 'HTTPS_PROXY="%s"\n' "$http"
        printf 'all_proxy="%s"\n' "$socks"
        printf 'ALL_PROXY="%s"\n' "$socks"
        printf 'no_proxy="%s"\n' "$noproxy"
        printf 'NO_PROXY="%s"\n' "$noproxy"
    } > "$tmp" || {
        rm -f "$tmp"
        return 1
    }

    chmod --reference="$file" "$tmp" 2>/dev/null || chmod 644 "$tmp"
    chown --reference="$file" "$tmp" 2>/dev/null || true
    mv "$tmp" "$file"
}

# 从文件中移除本脚本写入的所有代理变量行，保留其它内容。
_proxy_env_remove_file() {
    local file="$1"
    local -a kept=()
    local line key
    if [[ -f "$file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            key="${line%%=*}"
            key="${key#"${key%%[![:space:]]*}"}"
            key="${key%"${key##*[![:space:]]}"}"
            case "$key" in
                http_proxy|https_proxy|all_proxy|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|no_proxy|NO_PROXY)
                    continue
                    ;;
            esac
            kept+=("$line")
        done < "$file"
    fi

    local tmp
    tmp="${file}.proxy.$$"
    : > "$tmp" || return 1
    if ((${#kept[@]} > 0)); then
        printf '%s\n' "${kept[@]}" > "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || chmod 644 "$tmp"
    chown --reference="$file" "$tmp" 2>/dev/null || true
    mv "$tmp" "$file"
}


proxy_set_env() {
    local host="${1:-$PROXY_HOST}"
    local port="${2:-$PROXY_PORT}"
    local noproxy="${3:-$PROXY_NOPROXY}"

    if [[ "$(_platform_name)" != "Linux" ]]; then
        echo "⚠️ proxy set-env 仅支持 Linux"
        return 1
    fi

    if [[ ! "$port" =~ ^[0-9]+$ ]]; then
        echo "⚠️ 端口必须是数字: $port"
        return 1
    fi

    if ! command -v sudo >/dev/null 2>&1; then
        echo "⚠️ 未找到 sudo，无法申请 root 权限写入 /etc/environment"
        return 1
    fi

    local file="/etc/environment"

    echo "🔐 正在申请 root 权限写入 $file ..."
    if ! sudo -v; then
        echo "⚠️ 未获取 root 权限，/etc/environment 未修改"
        return 1
    fi

    if ! sudo bash -c "$(declare -f _proxy_env_configure_file); _proxy_env_configure_file '$file' '$host' '$port' '$noproxy'"; then
        echo "⚠️ 写入 $file 失败"
        return 1
    fi

    echo "✅ 系统代理已写入 $file"
    echo ""
    echo "HTTP    : http://${host}:${port}"
    echo "HTTPS   : http://${host}:${port}"
    echo "SOCKS   : socks5://${host}:${port}"
    echo "NO_PROXY: $noproxy"
    echo ""
    echo "ℹ️ /etc/environment 通常在新登录会话或重启后生效。"
    # read -p 是 bash 专有语法，zsh 下会被解析成 coprocess 报错；
    # 'var?prompt' 形式 bash/zsh 均支持。
    read -r "reply?是否现在重启使变量生效？[y/N]: "
    case "$reply" in
        y|Y|yes|YES|Yes)
            echo "🔄 正在重启系统 ..."
            sudo reboot
            ;;
        *)
            echo "ℹ️ 已跳过重启；请重新登录或重启后使用系统代理。"
            ;;
    esac

    return 0
}

# 清除 /etc/environment 中由 set-env 写入的系统级代理。
proxy_unset_env() {
    if [[ "$(_platform_name)" != "Linux" ]]; then
        echo "⚠️ proxy unset-env 仅支持 Linux"
        return 1
    fi

    if ! command -v sudo >/dev/null 2>&1; then
        echo "⚠️ 未找到 sudo，无法修改 /etc/environment"
        return 1
    fi

    local file="/etc/environment"
    echo "🔐 正在申请 root 权限清除 $file 中的代理配置 ..."
    if ! sudo -v; then
        echo "⚠️ 未获取 root 权限，$file 未修改"
        return 1
    fi

    if ! sudo bash -c "$(declare -f _proxy_env_remove_file); _proxy_env_remove_file '$file'"; then
        echo "⚠️ 清除失败"
        return 1
    fi

    echo "✅ 已从 $file 清除系统代理配置"
    echo "ℹ️ /etc/environment 的变更通常在新登录会话或重启后生效。"
    return 0
}


# ==========================================
# Proxy Gateway
# ==========================================

proxy() {
    case "${1-}" in
        help|-h|--help)
            proxy_help
            return 0
            ;;
        set-env)
            shift
            proxy_set_env "$@"
            return $?
            ;;
        unset-env)
            shift
            proxy_unset_env "$@"
            return $?
            ;;
    esac

    if [[ $# -eq 0 ]]; then
        if _environment_proxy_configured; then
            echo "ℹ️ /etc/environment 已配置代理，跳过桌面代理同步"
            return 0
        fi

        if _desktop_proxy; then
            proxy_on "$DESKTOP_PROXY_HOST" "$DESKTOP_PROXY_PORT" "$DESKTOP_PROXY_NOPROXY"
        else
            proxy_off
        fi
        return
    fi

    proxy_on "$@"
}

# 被统一加载时只注册命令，不自动修改当前 Shell 的代理环境变量。
