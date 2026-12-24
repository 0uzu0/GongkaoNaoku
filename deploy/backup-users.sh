#!/bin/sh
# 在线备份考公脑库的用户库（账号、做题记录、收藏、笔记等）。
#
# 用法（在 NAS 的项目目录内）：
#   sudo sh deploy/backup-users.sh
#   sudo sh deploy/backup-users.sh /volume1/backup/kaogong
#
# 做法：在运行中的容器里用 SQLite Online Backup API 读一份一致快照并导出到内存，
# 校验完整性后写到宿主机；不直接 cp 正在写入的数据库文件。

set -eu

cd "$(dirname "$0")/.."
out_dir=${1:-./backups}
mkdir -p "$out_dir"

stamp=$(date +%Y%m%d-%H%M%S)
out="$out_dir/users-$stamp.db"
tmp="$out.tmp"

cleanup() {
    rm -f "$tmp"
}
trap cleanup 0 1 2 15

echo "正在从运行中的 kaogong 容器导出一致性快照…"
docker compose exec -T kaogong python -c '
import sqlite3, sys
src = sqlite3.connect("file:/data/users.db?mode=ro", uri=True, timeout=30)
snapshot = sqlite3.connect(":memory:")
src.backup(snapshot)          # 在线一致性备份，不受并发写入影响
src.close()
sys.stdout.buffer.write(snapshot.serialize())
' > "$tmp"

test -s "$tmp" || { echo "备份失败：没有导出任何数据" >&2; exit 1; }

# 把备份读回内存，确认是完整、可打开的 SQLite 数据库（quick_check）
docker compose exec -T kaogong python -c '
import sqlite3, sys
data = sys.stdin.buffer.read()
if not data.startswith(b"SQLite format 3\x00"):
    raise SystemExit("备份校验失败：不是 SQLite 数据库文件")
db = sqlite3.connect(":memory:")
db.deserialize(data)
status = db.execute("PRAGMA quick_check").fetchone()[0]
if status != "ok":
    raise SystemExit("备份校验失败：" + status)
print(f"备份校验通过：{len(data)} 字节")
' < "$tmp"

mv "$tmp" "$out"
echo "已保存：$out"
echo "请把备份文件另拷到电脑或另一块盘；只放在 NAS 本机不算异地备份。"
