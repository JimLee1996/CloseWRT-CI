#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 用法：bash lib/target.sh list | load <target> | render <target> | check <target> [<symbols>]
# 退出码：0 成功（可能带 ::warning::）；1 声明不成立；2 用法错误。
# 声明不成立一律阻塞；设备清单为空、设备名不在符号清单里只警告（见 ADR-0010）。

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TARGETS_DIR=$REPO_ROOT/targets

TARGET_CONF_KEYS=(TARGET_SOURCE TARGET_BRANCH TARGET_PLATFORM TARGET_SUBTARGET)

# 角色文件；顺序即 render 的输出顺序。chip.config 与 diy.config 可缺失。
TARGET_CONFIG_REQUIRED=(hardware.config packages.config build.config)
TARGET_CONFIG_OPTIONAL=(chip.config diy.config)

_target_dir() {
	printf '%s/%s' "$TARGETS_DIR" "${1:-}"
}

_target_relpath() {
	local path=${1:-}
	case $path in
		"$REPO_ROOT"/*)
			printf '%s' "${path#"$REPO_ROOT"/}"
			;;
		*)
			printf '%s' "$path"
			;;
	esac
}

_target_name_is_valid() {
	local name=${1:-}
	case $name in
		'' | '.' | '..' | */*)
			return 1
			;;
	esac
	return 0
}

_target_require_dir() {
	local name=${1:-}
	local dir
	dir=$(_target_dir "$name")
	if [ ! -d "$dir" ]; then
		printf '%s: 目标目录不存在\n' "$(_target_relpath "$dir")" >&2
		return 1
	fi
	return 0
}

_target_conf_get() {
	local block=${1:-}
	local wanted=${2:-}
	local line key value
	while IFS= read -r line; do
		key=${line%%=*}
		[ "$key" = "$wanted" ] || continue
		value=${line#*=}
		printf '%s' "$value"
		return 0
	done <<EOF
$block
EOF
	return 0
}

_target_require_devices_file() {
	local name=${1:-}
	local file
	file=$(_target_dir "$name")/devices.txt
	if [ ! -f "$file" ]; then
		printf '%s: 缺少设备清单（空清单也要留下这个文件）\n' \
			"$(_target_relpath "$file")" >&2
		return 1
	fi
	return 0
}

_target_validate_declaration() {
	local name=${1:-}
	local dir file hit line_no
	dir=$(_target_dir "$name")

	_target_require_devices_file "$name" || return 1

	for file in "${TARGET_CONFIG_REQUIRED[@]}"; do
		if [ ! -f "$dir/$file" ]; then
			printf '%s: 缺少配置文件\n' "$(_target_relpath "$dir/$file")" >&2
			return 1
		fi
	done

	for file in "${TARGET_CONFIG_REQUIRED[@]}" "${TARGET_CONFIG_OPTIONAL[@]}"; do
		[ -f "$dir/$file" ] || continue
		hit=$(grep -n -F 'CONFIG_TARGET_DEVICE_' "$dir/$file" 2> /dev/null || true)
		[ -n "$hit" ] || continue
		line_no=${hit%%:*}
		printf '%s: 配置文件里不得声明设备（CONFIG_TARGET_DEVICE_），设备只在 devices.txt 里声明\n' \
			"$(_target_relpath "$dir/$file"):$line_no" >&2
		return 1
	done

	return 0
}

# 补一个末尾换行，否则两份配置的末行与首行会粘成一行（见 ADR-0010）。
_target_emit_file() {
	local file=${1:-}
	cat -- "$file"
	if [ -n "$(tail -c 1 -- "$file")" ]; then
		printf '\n'
	fi
	return 0
}

_target_device_lines() {
	local name=${1:-}
	local platform=${2:-}
	local subtarget=${3:-}
	local device devices
	devices=$(target_devices "$name") || return 1
	[ -n "$devices" ] || return 0
	while IFS= read -r device; do
		[ -n "$device" ] || continue
		printf 'CONFIG_TARGET_DEVICE_%s_%s_DEVICE_%s=y\n' "$platform" "$subtarget" "$device"
		printf 'CONFIG_TARGET_DEVICE_PACKAGES_%s_%s_DEVICE_%s=""\n' "$platform" "$subtarget" "$device"
	done <<EOF
$devices
EOF
	return 0
}

_target_read_conf() {
	local conf=${1:-}
	(
		set +u
		if ! . "$conf" > /dev/null 2>&1; then
			printf '%s: 无法解析，不是合法的 shell 赋值格式\n' "$(_target_relpath "$conf")" >&2
			exit 1
		fi

		local key value
		for key in "${TARGET_CONF_KEYS[@]}"; do
			eval "value=\${$key:-}"
			if [ -z "$value" ]; then
				printf '%s: 缺少必填项 %s\n' "$(_target_relpath "$conf")" "$key" >&2
				exit 1
			fi
		done

		for key in "${TARGET_CONF_KEYS[@]}"; do
			eval "value=\${$key}"
			printf '%s=%s\n' "$key" "$value"
		done
	)
}

target_list() {
	local root=$TARGETS_DIR
	local path names=""
	if [ ! -d "$root" ]; then
		printf '%s: target 根目录不存在\n' "$(_target_relpath "$root")" >&2
		return 1
	fi

	for path in "$root"/*; do
		[ -d "$path" ] || continue
		names="$names${path##*/}"$'\n'
	done

	[ -n "$names" ] || return 0
	printf '%s' "$names" | LC_ALL=C sort
	return 0
}

target_load() {
	local name=${1:-}
	_target_require_dir "$name" || return 1
	_target_read_conf "$(_target_dir "$name")/target.conf"
}

target_devices() {
	local name=${1:-}
	local file line
	_target_require_dir "$name" || return 1
	_target_require_devices_file "$name" || return 1
	file=$(_target_dir "$name")/devices.txt

	while IFS= read -r line || [ -n "$line" ]; do
		line=${line%$'\r'}
		line=${line#"${line%%[![:space:]]*}"}
		line=${line%"${line##*[![:space:]]}"}
		case $line in
			'' | '#'*)
				continue
				;;
		esac
		printf '%s\n' "$line"
	done < "$file"

	return 0
}

target_render() {
	local name=${1:-}
	local dir conf platform subtarget file
	_target_require_dir "$name" || return 1

	conf=$(_target_read_conf "$(_target_dir "$name")/target.conf") || return 1
	_target_validate_declaration "$name" || return 1

	dir=$(_target_dir "$name")
	platform=$(_target_conf_get "$conf" TARGET_PLATFORM)
	subtarget=$(_target_conf_get "$conf" TARGET_SUBTARGET)

	printf 'CONFIG_TARGET_%s=y\n' "$platform"
	printf 'CONFIG_TARGET_%s_%s=y\n' "$platform" "$subtarget"
	_target_device_lines "$name" "$platform" "$subtarget" || return 1

	for file in chip.config hardware.config packages.config diy.config build.config; do
		[ -f "$dir/$file" ] || continue
		_target_emit_file "$dir/$file"
	done

	return 0
}

target_check() {
	local name=${1:-}
	local symbols=${2:-}
	local dir devices_file
	_target_require_dir "$name" || return 1
	dir=$(_target_dir "$name")
	devices_file="$dir/devices.txt"

	_target_read_conf "$dir/target.conf" > /dev/null || return 1
	_target_validate_declaration "$name" || return 1

	if [ -n "$symbols" ] && [ ! -f "$symbols" ]; then
		printf '%s: 符号清单文件不存在\n' "$(_target_relpath "$symbols")" >&2
		return 1
	fi

	local device_count devices
	devices=$(target_devices "$name") || return 1
	if [ -n "$devices" ]; then
		device_count=$(printf '%s\n' "$devices" | grep -c . || true)
	else
		device_count=0
	fi
	if [ "$device_count" -eq 0 ]; then
		printf '::warning::%s: 设备清单为空，这个 target 不会产出任何固件\n' "$(_target_relpath "$devices_file")"
	fi

	if [ -n "$symbols" ] && [ "$device_count" -gt 0 ]; then
		local device
		while IFS= read -r device; do
			[ -n "$device" ] || continue
			if ! grep -q -F "DEVICE_${device}=" "$symbols"; then
				printf '::warning::%s: 设备 %s 不在符号清单 %s 里，可能是源码库改名或本仓库写错\n' \
					"$(_target_relpath "$devices_file")" "$device" "$(_target_relpath "$symbols")"
			fi
		done <<EOF
$devices
EOF
	fi

	return 0
}

_target_cli_main() {
	local command=${1:-}
	if [ "$#" -gt 0 ]; then
		shift
	fi

	case $command in
		list)
			if [ "$#" -gt 0 ]; then
				printf '子命令 list 不接受参数（它列的是全部 target）\n' >&2
				return 2
			fi
			target_list
			return $?
			;;
		load | render | check)
			;;
		'')
			printf '用法：%s list\n' "${BASH_SOURCE[0]}" >&2
			printf '      %s {load|render|check} <target> [<symbols>]\n' "${BASH_SOURCE[0]}" >&2
			return 2
			;;
		*)
			printf '未知子命令：%s\n' "$command" >&2
			return 2
			;;
	esac

	local name=${1:-}
	if [ -z "$name" ]; then
		printf '子命令 %s 缺少 <target> 参数\n' "$command" >&2
		return 2
	fi
	if ! _target_name_is_valid "$name"; then
		printf '非法的 target 名：%s（应当是 targets/ 下的目录名，不含路径分隔符）\n' "$name" >&2
		return 2
	fi

	case $command in
		load)
			if [ "$#" -ne 1 ]; then
				printf '子命令 load 只接受一个 <target> 参数\n' >&2
				return 2
			fi
			target_load "$name"
			;;
		render)
			if [ "$#" -ne 1 ]; then
				printf '子命令 render 只接受一个 <target> 参数\n' >&2
				return 2
			fi
			target_render "$name"
			;;
		check)
			if [ "$#" -gt 2 ]; then
				printf '子命令 check 只接受 <target> [<symbols>] 参数\n' >&2
				return 2
			fi
			target_check "$name" "${2:-}"
			;;
	esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	_target_cli_main "$@"
	exit $?
fi
