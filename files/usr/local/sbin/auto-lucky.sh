#!/bin/sh
# 固件首次启动 / sysupgrade 后自动安装 Lucky（默认 XiaoJV 轻量版）
# 已存在 /usr/bin/lucky 则直接退出；失败不影响开机，下次启动会重试。
#
# 注意：本脚本与 init 脚本的命名都不能以 lucky 开头，
# 因为官方 install.sh 会用 /etc/init.d/lucky* 判定"已有 Lucky 安装"。
#
# 可调默认值（直接改本文件顶部）：
#   LUCKY_VERSION  发布站版本目录名，如 v3.10.0beta / v3.8.1
#   LUCKY_PRODUCT  产品变体，如 xiaojv / lucky / xiaoman / wanji / xiaojv_waf
#   LUCKY_URL      发布站根地址（可改为自建镜像/内网 mirror）

set -u

PRODUCT="${LUCKY_PRODUCT:-xiaojv}"
VERSION="${LUCKY_VERSION:-v3.10.0beta}"
URL="${LUCKY_URL:-https://release.66666.host}"
WORK=/tmp/auto-lucky
LOG="$WORK/install.log"

log() { logger -t auto-lucky "$*" 2>/dev/null; echo "$*"; }

[ -x /usr/bin/lucky ] && exit 0

mkdir -p "$WORK" 2>/dev/null || exit 1

fetch() {
	# $1=url  $2=outfile
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --connect-timeout 8 --max-time 90 -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then
		wget -q -O "$2" --timeout 30 "$1"
	elif command -v uclient-fetch >/dev/null 2>&1; then
		uclient-fetch -q -O "$2" "$1"
	else
		return 127
	fi
}

# 等待联网（最长约 20 分钟，PPPoE 拨号常要一两分钟）
i=0
while [ "$i" -lt 120 ]; do
	if fetch "$URL/" /dev/null 2>/dev/null; then break; fi
	i=$((i + 1))
	sleep 10
done
if [ "$i" -ge 120 ]; then
	log "等待联网超时（20 分钟），下次开机会重试"
	exit 1
fi

# 下载官方 install.sh（重试 5 次）
n=0
ok=0
while [ "$n" -lt 5 ]; do
	if fetch "$URL/install.sh" "$WORK/install.sh" && [ -s "$WORK/install.sh" ]; then
		ok=1
		break
	fi
	n=$((n + 1))
	sleep 10
done
if [ "$ok" != 1 ]; then
	log "下载 install.sh 失败，下次开机会重试"
	exit 1
fi

log "开始安装 Lucky ${VERSION} (${PRODUCT})，方式 apk"
sh "$WORK/install.sh" "$URL" --version "$VERSION" --product "$PRODUCT" --method apk --yes >"$LOG" 2>&1
rc=$?

# 如果固件里残留了以前 tar 方式装的 Lucky（如 /usr/local/sbin/lucky 或旧启动项），
# 官方 installer 会拒绝混装：先按官方流程卸载旧程序（保留配置），再重试一次。
if [ "$rc" -ne 0 ] && grep -q '检测到 tar 安装' "$LOG" 2>/dev/null; then
	log "检测到旧 tar 安装残留，先卸载旧程序（保留配置）再重试"
	sh "$WORK/install.sh" --uninstall --yes >>"$LOG" 2>&1
	rc=$?
	if [ "$rc" -eq 0 ]; then
		sh "$WORK/install.sh" "$URL" --version "$VERSION" --product "$PRODUCT" --method apk --yes >>"$LOG" 2>&1
		rc=$?
	fi
fi

if [ "$rc" -ne 0 ] || [ ! -x /usr/bin/lucky ]; then
	log "安装失败 rc=${rc}，日志 $LOG，下次开机会重试"
	tail -n 5 "$LOG" 2>/dev/null | while read -r line; do log "  $line"; done
	exit 1
fi

# 刷新 LuCI 菜单缓存，让 Lucky 页面立即出现
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload 2>/dev/null
[ -x /etc/init.d/lucky ] && {
	/etc/init.d/lucky enable 2>/dev/null
	/etc/init.d/lucky running >/dev/null 2>&1 || /etc/init.d/lucky start 2>/dev/null
}

log "Lucky 安装完成"
exit 0
