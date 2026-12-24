#!/bin/sh
# 一键升级考公脑库 NAS 容器（GitHub 云构建 + GHCR 拉取）。
#
# 用法（在 NAS 上任意 shell 里执行，NAS 需要能访问 GHCR）：
#   curl -fsSL https://raw.githubusercontent.com/0uzu0/GongkaoNaoku/master/deploy/update-nas.sh | sudo sh
#
# 可选参数：
#   --dir <项目目录>     默认 /volume1/docker/kaogong-naoku（也可设环境变量 KAOGONG_DIR）
#   --expect-ver <版本>  期望的页面版本号（如 20261224g），不符视为升级失败并自动回退
#   --use-latest         忽略 .env 里固定的 KAOGONG_IMAGE，改用 ghcr.io/0uzu0/gongkaonaoku:latest
#   --skip-backup        跳过用户库备份（不推荐）
#   --timeout <秒>       等待容器健康的超时，默认 180
#
# 脚本会：备份用户库 → 记住旧镜像 → 拉取新镜像 → 重建容器 → 等健康 → 校验版本；
# 任一步失败，自动用旧镜像回退并恢复原 .env。
set -eu

APP_DIR=/volume1/docker/kaogong-naoku
EXPECT_VER=""
USE_LATEST=0
SKIP_BACKUP=0
TIMEOUT=180

while [ $# -gt 0 ]; do
    case "$1" in
        --dir) APP_DIR=${2:?--dir 需要目录}; shift 2 ;;
        --expect-ver) EXPECT_VER=${2:?--expect-ver 需要版本号}; shift 2 ;;
        --use-latest) USE_LATEST=1; shift ;;
        --skip-backup) SKIP_BACKUP=1; shift ;;
        --timeout) TIMEOUT=${2:?--timeout 需要秒数}; shift 2 ;;
        -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
done

[ -d "$APP_DIR" ] || { echo "项目目录不存在：$APP_DIR（可用 --dir 指定）" >&2; exit 1; }
cd "$APP_DIR"

if [ "$(id -u)" = "0" ]; then
    SUDO=""
else
    SUDO="sudo"
fi

if $SUDO docker compose version >/dev/null 2>&1; then
    DC="$SUDO docker compose"
elif command -v docker-compose >/dev/null 2>&1; then
    DC="$SUDO docker-compose"
else
    echo "找不到 docker compose / docker-compose" >&2; exit 1
fi

CONTAINER=kaogong-naoku
STAMP=$(date +%Y%m%d-%H%M%S)
ENV_FILE="$APP_DIR/.env"

HOST_PORT=8300
if [ -f "$ENV_FILE" ]; then
    HOST_PORT=$(sed -n 's/^KAOGONG_HOST_PORT=//p' "$ENV_FILE" | tail -n 1)
    [ -n "$HOST_PORT" ] || HOST_PORT=8300
fi

say() { printf '\n=== %s\n' "$1"; }

# ---------- 0. 旧镜像与旧配置留档（用于回退） ----------
say "记录当前运行状态"
OLD_IMAGE_ID=$($SUDO docker inspect -f '{{.Image}}' "$CONTAINER" 2>/dev/null || echo "")
OLD_IMAGE_REF=$($SUDO docker inspect -f '{{.Config.Image}}' "$CONTAINER" 2>/dev/null || echo "")
[ -n "$OLD_IMAGE_ID" ] || { echo "找不到容器 $CONTAINER，请确认项目目录与容器名" >&2; exit 1; }
echo "当前镜像 ID：$OLD_IMAGE_ID"
echo "当前镜像引用：$OLD_IMAGE_REF"

if [ -f "$ENV_FILE" ]; then
    cp "$ENV_FILE" "$ENV_FILE.bak.$STAMP"
    echo "已备份 .env → $ENV_FILE.bak.$STAMP"
fi

restore_env() {
    if [ -f "$ENV_FILE.bak.$STAMP" ]; then
        cp "$ENV_FILE.bak.$STAMP" "$ENV_FILE"
        echo "已恢复原 .env"
    fi
}

rollback() {
    say "升级失败，正在回退到旧镜像 $OLD_IMAGE_ID"
    if [ -n "$OLD_IMAGE_ID" ]; then
        # 回退期间固定旧镜像 ID（latest 已被新镜像覆盖，不能再指向 latest）
        if [ -f "$ENV_FILE" ]; then
            if grep -q '^KAOGONG_IMAGE=' "$ENV_FILE" 2>/dev/null; then
                sed -i "s|^KAOGONG_IMAGE=.*|KAOGONG_IMAGE=$OLD_IMAGE_ID|" "$ENV_FILE"
            else
                printf '\nKAOGONG_IMAGE=%s\n' "$OLD_IMAGE_ID" >> "$ENV_FILE"
            fi
        fi
        $DC up -d >/dev/null 2>&1 || $DC up -d
        echo "回退完成：.env 已固定为旧镜像 $OLD_IMAGE_ID"
        echo "如需切回最新构建：把 .env 里 KAOGONG_IMAGE 改成 ghcr.io/0uzu0/gongkaonaoku:latest 再执行 sudo docker compose up -d"
        echo "排查日志：sudo docker compose logs --tail=50 kaogong"
    fi
}

# ---------- 1. 备份用户库 ----------
if [ "$SKIP_BACKUP" = "0" ]; then
    say "备份用户库"
    out_dir=${KAOGONG_BACKUP_DIR:-$APP_DIR/backups}
    mkdir -p "$out_dir"
    out="$out_dir/users-$STAMP.db"
    if $DC exec -T kaogong python -c '
import sqlite3, sys
src = sqlite3.connect("file:/data/users.db?mode=ro", uri=True, timeout=30)
snap = sqlite3.connect(":memory:")
src.backup(snap)
src.close()
sys.stdout.buffer.write(snap.serialize())
' > "$out.tmp" 2>/dev/null && [ -s "$out.tmp" ]; then
        mv "$out.tmp" "$out"
        echo "已备份：$out"
    else
        rm -f "$out.tmp"
        echo "备份失败：请检查容器是否正在运行，必要时用 --skip-backup 跳过" >&2
        exit 1
    fi
else
    echo "已跳过用户库备份"
fi

# ---------- 2. 决定拉取哪个镜像 ----------
if [ "$USE_LATEST" = "1" ]; then
    say "改为使用 latest 标签"
    if [ -f "$ENV_FILE" ]; then
        if grep -q '^KAOGONG_IMAGE=' "$ENV_FILE"; then
            sed -i 's|^KAOGONG_IMAGE=.*|KAOGONG_IMAGE=ghcr.io/0uzu0/gongkaonaoku:latest|' "$ENV_FILE"
        else
            printf '\nKAOGONG_IMAGE=ghcr.io/0uzu0/gongkaonaoku:latest\n' >> "$ENV_FILE"
        fi
    fi
elif [ -f "$ENV_FILE" ] && grep -q '^KAOGONG_IMAGE=' "$ENV_FILE"; then
    pinned=$(sed -n 's/^KAOGONG_IMAGE=//p' "$ENV_FILE" | tail -n 1)
    case "$pinned" in
        *:latest) : ;;
        *) echo "注意：.env 固定了 KAOGONG_IMAGE=$pinned，拉到的仍是固定版本；如需跟进最新构建请加 --use-latest" ;;
    esac
fi

# ---------- 3. 拉取并重建 ----------
say "拉取镜像并重建容器"
$DC pull
$DC up -d --remove-orphans

# ---------- 4. 等待健康 ----------
say "等待服务就绪"
i=0
ok=0
while [ "$i" -lt "$TIMEOUT" ]; do
    status=$($SUDO docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$CONTAINER" 2>/dev/null || echo unknown)
    if [ "$status" = "healthy" ] || [ "$status" = "running" ]; then
        if curl -fsS -m 5 "http://127.0.0.1:$HOST_PORT/" >/dev/null 2>&1; then
            ok=1
            break
        fi
    fi
    i=$((i + 3))
    sleep 3
done

if [ "$ok" != "1" ]; then
    echo "服务在 ${TIMEOUT}s 内没有就绪" >&2
    $DC logs --tail=50 kaogong || true
    rollback
    exit 1
fi
echo "服务已就绪"

# ---------- 5. 校验页面版本 ----------
if [ -n "$EXPECT_VER" ]; then
    say "校验页面版本（期望 $EXPECT_VER）"
    served=$(curl -fsS -m 10 "http://127.0.0.1:$HOST_PORT/index.html" | grep -o 'kg-app-ver" content="[^"]*"' | head -n 1 | sed 's/.*content="//;s/"//' || true)
    echo "页面版本：${served:-读取失败}"
    if [ "$served" != "$EXPECT_VER" ]; then
        echo "版本不符，回退" >&2
        rollback
        exit 1
    fi
fi

say "升级完成"
$DC ps
echo
echo "接下来在浏览器打开站点并强制刷新一次（Ctrl+Shift+R），确认看到新界面。"
echo "若用户库结构有变且需回退：用备份 $APP_DIR/backups/users-$STAMP.db 按 docs 第 4.2 节恢复。"
