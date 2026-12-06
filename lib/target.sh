#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#target 读取器：把一个 `targets/<name>/` 目录读成"变量集合 + 校验结果"。
#这是整个重构唯一的测试切面——所有声明失败模式都经过这一层：
#  target.conf 缺键、配置文件缺失、配置里偷偷声明设备、设备名写错、设备清单为空。
#
#契约（CLI，已被 workflow 固定，不要改）：
#  bash lib/target.sh list                          # 打印全部 target 名，一行一个（零参数）
#  bash lib/target.sh load    <target>              # 打印四个变量，key=value 每行一个
#  bash lib/target.sh devices <target>              # 打印启用的裸设备名，一行一个
#  bash lib/target.sh render  <target>              # 打印完整 .config 片段到 stdout
#  bash lib/target.sh check   <target> [<symbols>]  # 校验，见 target_check
#
#`list` 是"有哪些 target"的唯一答案：CI 的矩阵与选择串解析都从它取，不再另抄一份名单。
#它列的是**目录名**（不是路径），顺序固定为 LC_ALL=C sort——文件系统给出的目录序
#在不同机器上不一样，不排序会让同一份仓库在两台机器上列出两种顺序。
#它不接受 <target>：它列的是全部；静默忽略参数会让 `list mt7981` 看起来"查了 mt7981"。
#
#退出码：
#  0 成功（允许有 ::warning::）
#  1 前置失败：目录缺失、target.conf 缺键、配置文件缺失或含被禁止的设备声明
#  2 用法错误：子命令未知、参数个数不对、target 名不像目录名、list 带了参数
#
#失败处理分层（与父规格一致）：
#  - 声明本身不成立（缺键/缺文件/两处声明设备）→ 阻塞，退出码 1。
#    这类情况下产物**确定**不可信，编出来只会浪费一次完整编译。
#  - 声明与实际可能不符（设备清单为空、设备名不在源码库符号清单里）→ ::warning::，退出码 0。
#    源码库设备名会随源码线变动，阻塞会让发布卡死；但必须留下显式信号。
#
#「设备清单为空」与「设备清单文件不存在」必须分开，这是本文件最容易改错的一处：
#  文件**存在但只有注释** = 这个 target 声明了「暂时不产出固件」→ warning + 0。
#  文件**根本不存在**       = 声明没写完，产物是零设备 → 阻塞 + 1。
#把前者也改成失败会误伤合法的空清单；把后者放过则会产出一份「全绿但零设备」的固件。
#
#可覆盖的环境变量：
#  TARGETS_DIR  target 目录的根，默认 <仓库根>/targets。测试用它指向 tests/fixtures，
#               这样夹具与真实 target 走同一条代码路径（而不是另一套"测试专用"分支）。
#               "有值就用、没值就用默认"这条规则只在这里实现一次：下面所有子命令都直接
#               读 $TARGETS_DIR，不再各自写一遍 ${TARGETS_DIR:-...}。抄第二份的危险不在
#               重复本身，而在改兜底时只改到其中一处——那时 list 与 load 会对同一个仓库
#               给出不同的答案，而这种分叉在 CI 上只表现为"矩阵里少了一个 target"。
#               注意"没给"有两种样子：变量不存在，与变量存在但为空串（workflow 的 env:
#               块把未定义的输入渲染成空串）。`:-` 两种都兜住。

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TARGETS_DIR=${TARGETS_DIR:-$REPO_ROOT/targets}

#四个必填键，顺序即 `load` 的输出顺序（固定，调用方按行解析）
TARGET_CONF_KEYS=(TARGET_SOURCE TARGET_BRANCH TARGET_PLATFORM TARGET_SUBTARGET)

#三份配置文件，顺序即 `render` 的输出顺序
TARGET_CONFIG_FILES=(chip.config packages.config general.config)

#---------------- 内部工具 ----------------

#_target_dir <target>：把目录名拼成路径。只做拼接，不校验存在性。
_target_dir() {
	printf '%s/%s' "$TARGETS_DIR" "${1:-}"
}

#_target_relpath <路径>：诊断信息里的路径统一成"相对仓库根"。
#  默认 TARGETS_DIR 是绝对路径，直接打出来会在 CI 日志里变成一长串机器路径，
#  而读日志的人只关心 targets/mt7981/target.conf。仓库外的路径（例如调用方给的
#  /tmp 下符号清单）原样保留——不能为了好看就把绝对路径截成无法定位的片段。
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

#_target_name_is_valid <target>：目录名合法性。
#拒绝路径分隔符与 . / ..，否则 target 名可以把读取器带出 targets/（读别的目录、
#或让错误信息指向一个与声明无关的位置）。这类调用属于调用方写错，按用法错误处理。
_target_name_is_valid() {
	local name=${1:-}
	case $name in
		'' | '.' | '..')
			return 1
			;;
		*/*)
			return 1
			;;
	esac
	return 0
}

#_target_require_dir <target>：目录必须存在，否则把路径打给 stderr 并返回 1。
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

#_target_conf_get <conf 块> <键>：从 _target_read_conf 的输出里取一个值。
#conf 块是 key=value 行；值本身可能含 =（例如 URL），所以只在第一个 = 处切开。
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

#_target_require_devices_file <target>：devices.txt 必须存在，否则点名文件并返回 1。
#  这里区分的是两件**不同**的事，混为一谈就是本文件曾经的那个缺陷：
#    - 文件存在但只有注释/空行 → 这个 target 声明了「暂时不产出固件」，合法，不阻塞。
#    - 文件根本不存在         → 声明没写完。产物会是零设备，必须阻塞。
#  设备清单是设备的唯一真相来源（见 _target_validate_declaration 的说明），
#  一个不存在的真相来源不能被读成「零台设备」——那会产出一份全绿但零设备的固件。
_target_require_devices_file() {
	local name=${1:-}
	local file
	file=$(_target_dir "$name")/devices.txt
	if [ ! -f "$file" ]; then
		printf '%s: 缺少设备清单（设备的唯一真相来源；空的清单也要留下这个文件）\n' \
			"$(_target_relpath "$file")" >&2
		return 1
	fi
	return 0
}

#_target_validate_declaration <target>：整个声明目录的完整性与自洽性校验。
#  三件事，任一不成立都是声明不成立 → 产物确定不可信 → 阻塞：
#    1. devices.txt 存在（设备的唯一真相来源，见 _target_require_devices_file）
#    2. 三份配置文件都在
#    3. 配置文件里没有第二处设备声明
#  放在 emit 之前单独跑一趟：边校验边输出的话，失败时调用方已经拿到半份配置了。
_target_validate_declaration() {
	local name=${1:-}
	local dir file hit line_no
	dir=$(_target_dir "$name")

	#设备清单排在最前：它是唯一真相来源，缺了它其余校验都没有意义
	_target_require_devices_file "$name" || return 1

	for file in "${TARGET_CONFIG_FILES[@]}"; do
		if [ ! -f "$dir/$file" ]; then
			printf '%s: 缺少配置文件\n' "$(_target_relpath "$dir/$file")" >&2
			return 1
		fi
	done

	#设备的唯一真相来源是 devices.txt。配置文件里只要提到 CONFIG_TARGET_DEVICE_
	#（哪怕是注释掉的）就是第二处声明——旧工作流正是靠"取消注释"来启用设备，
	#这个习惯必须在这里被挡住，否则两处声明会给出两个不一致的答案。
	for file in "${TARGET_CONFIG_FILES[@]}"; do
		hit=$(grep -n -F 'CONFIG_TARGET_DEVICE_' "$dir/$file" 2> /dev/null || true)
		[ -n "$hit" ] || continue
		line_no=${hit%%:*}
		printf '%s: 配置文件里不得声明设备（CONFIG_TARGET_DEVICE_），设备只在 devices.txt 里声明\n' \
			"$(_target_relpath "$dir/$file"):$line_no" >&2
		return 1
	done

	return 0
}

#_target_emit_file <路径>：原样输出文件内容，并保证它以一个换行结束。
#  targets/*/chip.config 的末字节是 y（忠实于原文，无换行）。直接 cat 会把它的末行
#  和下一个文件的首行粘成 `CONFIG_...=y#######...`：对 bool 无害，对 int/hex/string
#  会让整个符号丢失，而以 # 开头的粘连行会被 conf 读成 unexpected data 丢弃。
#  这里只补分隔换行，不碰文件本身、不改任何已有行。
_target_emit_file() {
	local file=${1:-}
	cat -- "$file"
	#命令替换会吃掉末尾换行：末字节是 \n 时展开为空，否则拿到那个字节
	if [ -n "$(tail -c 1 -- "$file")" ]; then
		printf '\n'
	fi
	return 0
}

#_target_device_lines <target>：把 devices.txt 展开成每台设备两行。
#  启用行 + 包覆盖行（覆盖默认为空串），platform/subtarget 取自 target.conf。
#  先取回全部设备名、再展开，不写成 `target_devices | while ...`：
#  管道的退出码只取最后一条命令，target_devices 的失败会被彻底吞掉；末尾再补一句
#  return 0 更会把失败状态直接抹平，于是"设备清单缺失"看起来像"零台设备"。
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

#_target_read_conf <target.conf 路径>：读出四个必填键并打印 key=value。
#  target.conf 是 shell 赋值格式，"由脚本 source 后直接读取"是它定下的契约，
#  所以这里也 source，不另写一个解析器（两份解析会分叉）。
#  但 source 放在子 shell 里做：库不能把 TARGET_* 泄进调用方环境，也不能被它的
#  set -u 之类选项影响。任一键缺失或为空 → stderr 指出文件与键名，返回 1。
#
#  先整体校验、后统一打印（两趟）：一趟边查边印的话，缺键时调用方已经拿到
#  前几个键了——半份声明比没有声明更危险，它看起来是完整的。
_target_read_conf() {
	local conf=${1:-}
	(
		#子 shell 内不做 set -e/-u：target.conf 允许只写部分键，缺键由下面的循环统一报
		set +u
		if ! . "$conf" > /dev/null 2>&1; then
			printf '%s: 无法解析，不是合法的 shell 赋值格式\n' "$(_target_relpath "$conf")" >&2
			exit 1
		fi

		local key value
		for key in "${TARGET_CONF_KEYS[@]}"; do
			#间接取值：bash 3.2 没有关联数组，${!key} 是唯一的按名取值方式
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

#---------------- 子命令：list ----------------
#打印 targets/ 下的目录名，一行一个，顺序固定为 LC_ALL=C sort。
#  只认根下一级的**目录**：targets/README.md 是文档，不是 target；target 内部的
#  scripts/ 等子目录也不属于这一层。glob 天然不匹配隐藏目录（.git 之类），无需额外过滤。
#  空根 → 打印空、返回 0：一个 target 都没有是合法状态，由调用方决定要不要报错。
#  根不存在 → 返回 1：targets/ 整个丢了与"没有 target"是两件事，不能混为一谈——
#    混了以后 CI 会拿一张空矩阵去跑，以"没有要编译的目标"的样子全绿结束。
#  先收集再排序，不写成 `for ... done | sort`：管道的退出码只取最后一条命令，
#  循环里的失败会被 sort 的 0 掩盖。这里唯一的失败源（根缺失）在循环之前就判掉了。
target_list() {
	#直接用 $TARGETS_DIR：兜底只发生在文件顶部的 ${TARGETS_DIR:-$REPO_ROOT/targets} 一处。
	#这里再写一次 ${TARGETS_DIR:-} 会变成"同一个默认值有两个来源"——将来改了顶部的兜底
	#（例如换成从 target.conf 读），list 会安静地继续用另一套规则，而其余子命令已经换了。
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

#---------------- 子命令：load ----------------
#打印四个 key=value。成功 0；目录缺失或任一键缺失/为空 → 1。
target_load() {
	local name=${1:-}
	_target_require_dir "$name" || return 1
	_target_read_conf "$(_target_dir "$name")/target.conf"
}

#---------------- 子命令：devices ----------------
#打印裸设备名，一行一个，顺序同 devices.txt。
#  跳过空行与 # 注释（允许行首空白），两端空白都剥掉：设备名会被直接拼进
#  CONFIG_..._DEVICE_<名字>=y，多一个空格就造出一个源码库里不存在的符号，
#  而这个错误要到构建时才暴露。
#  文件存在但没有设备 → 打印空、返回 0（合法的「暂时不产出」声明）。
#  文件不存在         → 声明不完整，点名文件并返回 1。
#  不用 grep -v '^#'：那样会把"行首带空格的注释"当成设备名漏出去。
target_devices() {
	local name=${1:-}
	local file line
	_target_require_dir "$name" || return 1
	_target_require_devices_file "$name" || return 1
	file=$(_target_dir "$name")/devices.txt

	while IFS= read -r line || [ -n "$line" ]; do
		#先剥 CR（CRLF 夹具在 macOS 与 Linux 上要读出同一个名字），再剥两端空白。
		#这两个参数展开是 bash 3.2 下剥空白最稳的写法：不需要外部命令，也不依赖
		#extglob（bash 3.2 默认不开）。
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

#---------------- 子命令：render ----------------
#把 target 目录拼成完整的 .config 片段，打到 stdout。
#  段序：设备行 → chip.config → packages.config → general.config。
#  这个顺序会让 PACKAGES 段落在 MISC 之后（chip.config 里已含 MISC），是 Issue #2
#  已知并接受的结构变化；render 不重排配置内容，也不做去重/排序/规范化——
#  源码库 .config 的段序与注释本身就是给人看的，改动它等于制造无意义的 diff。
#  先校验后输出：失败时调用方不能拿到半份配置。
target_render() {
	local name=${1:-}
	local dir conf platform subtarget file
	_target_require_dir "$name" || return 1

	#target.conf 先读：缺键属于声明不成立，比缺文件更根本
	conf=$(_target_read_conf "$(_target_dir "$name")/target.conf") || return 1

	#devices.txt 缺失、三份配置文件缺失、"配置文件里偷偷声明设备"都在这里被挡住。
	#注意校验必须发生在任何输出之前：render 的契约是失败时不给出半份配置。
	_target_validate_declaration "$name" || return 1

	dir=$(_target_dir "$name")
	platform=$(_target_conf_get "$conf" TARGET_PLATFORM)
	subtarget=$(_target_conf_get "$conf" TARGET_SUBTARGET)

	_target_device_lines "$name" "$platform" "$subtarget" || return 1

	for file in "${TARGET_CONFIG_FILES[@]}"; do
		_target_emit_file "$dir/$file"
	done

	return 0
}

#---------------- 子命令：check ----------------
#把"声明是否自洽、是否与源码库对得上"一次查完。分层：
#  阻塞（1）：缺目录/缺键/缺 devices.txt/缺配置文件/配置文件里又声明设备
#            ——产物确定不可信。
#  warning（0，stdout 上的 ::warning::）：设备清单为空（文件存在）、设备名不在符号清单里——
#    声明可能已过时，但阻塞会让发布卡死在源码库改名上。
#  warning 走 stdout：GitHub Actions 只从 stdout 收集注解，写 stderr 等于没发。
#  <symbols> 可选：不提供就跳过符号校验（没有源码库时也要能查自洽性）。
target_check() {
	local name=${1:-}
	local symbols=${2:-}
	local dir file devices_file
	_target_require_dir "$name" || return 1
	dir=$(_target_dir "$name")
	devices_file="$dir/devices.txt"

	#先做全部阻塞校验：声明不成立时不应再报衍生问题，否则根因被淹没。
	#devices.txt 缺失在这里就被挡住——它不能落到下面那条"设备清单为空"的 warning 上，
	#否则"忘了提交清单"会被降级成一句可忽略的提示。
	_target_read_conf "$dir/target.conf" > /dev/null || return 1
	_target_validate_declaration "$name" || return 1

	#给了清单却读不到，是用法/环境错误，不能当成"没给清单"静默放过
	if [ -n "$symbols" ] && [ ! -f "$symbols" ]; then
		printf '%s: 符号清单文件不存在\n' "$(_target_relpath "$symbols")" >&2
		return 1
	fi

	#设备清单存在但没有设备：合法但可疑，发 warning。
	#grep -c 在零匹配时返回 1，必须 || true，否则 set -e 会把它当成失败；
	#但 target_devices 自己的失败**不能**被同一个 || true 吞掉，所以先单独取回来。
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

	#设备名不在源码库符号清单里：可能是源码库改名，也可能是本仓库写错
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

#---------------- CLI 入口 ----------------
#只在被直接执行时跑；被 source 时什么都不做，调用方直接调 target_load 等函数。
_target_cli_main() {
	local command=${1:-}
	if [ "$#" -gt 0 ]; then
		shift
	fi

	case $command in
		#list 列的是全部 target，所以它没有 <target> 参数。多给一个就说明调用方
		#把命令写错了（例如想调 load 却写成 list），静默忽略会让它看起来成功了。
		list)
			if [ "$#" -gt 0 ]; then
				printf '子命令 list 不接受参数（它列的是全部 target）\n' >&2
				return 2
			fi
			target_list
			return $?
			;;
		load | devices | render | check)
			;;
		'')
			printf '用法：%s list\n' "${BASH_SOURCE[0]}" >&2
			printf '      %s {load|devices|render|check} <target> [<symbols>]\n' "${BASH_SOURCE[0]}" >&2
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
		devices)
			if [ "$#" -ne 1 ]; then
				printf '子命令 devices 只接受一个 <target> 参数\n' >&2
				return 2
			fi
			target_devices "$name"
			;;
		render)
			if [ "$#" -ne 1 ]; then
				printf '子命令 render 只接受一个 <target> 参数\n' >&2
				return 2
			fi
			target_render "$name"
			;;
		check)
			#check 的第二个参数是可选的符号清单；多于两个就是写错了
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
