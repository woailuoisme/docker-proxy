#!/bin/sh
set -e

# 日志输出
log() {
	dt=$(date '+%Y-%m-%d %H:%M:%S')
	echo "${dt} [$1] - $2"
}

log "INFO" "Initializing Caddy environment..."

# 1. 环境自检
log "INFO" "Config file: /etc/caddy/Caddyfile"
current_user=$(whoami)
log "INFO" "Current user: ${current_user}"

# 2. 验证配置语法
if caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
	log "SUCCESS" "Configuration syntax validation passed"
else
	log "ERROR" "Configuration syntax error:"
	caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
	exit 1
fi

# 3. 启动服务
log "INFO" "Starting Caddy server..."
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
