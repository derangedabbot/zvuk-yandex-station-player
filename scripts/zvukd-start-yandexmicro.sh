#!/bin/sh
export ZVUK_MODE="${ZVUK_MODE:-station}"
export ZVUK_HOST="192.168.1.215"
export ZVUK_PLATFORM="yandexmicro"
rm -f /run/zvukd.sock
setsid /data/local/opt/zvuk/bin/zvukd >> /data/local/tmp/zvukd.log 2>&1 < /dev/null &
pkill -f "TCP-LISTEN:8081" 2>/dev/null
setsid /opt/bin/socat -t 10 TCP-LISTEN:8081,fork,reuseaddr EXEC:/data/local/opt/zvuk/scripts/panel-handler.sh >/dev/null 2>&1 < /dev/null &
exit 0
