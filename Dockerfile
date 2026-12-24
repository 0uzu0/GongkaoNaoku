# 考公脑库 · NAS 容器镜像（由 GitHub Actions 构建并推送 GHCR；NAS 只负责拉取）
#
# 构建阶段：用仓库自带的分卷合并出纯题库 kaogong.db。
# 运行阶段：只保留运行所需文件 + 题库 + 图片；账号/学习记录在 /data 命名卷。
# 本地运行方式不变；容器内以非 root 运行，根文件系统只读。

# 基础镜像仅在 GitHub Actions 构建时使用；需要换源时可在工作流加 build-args，无需 NAS 配置。
ARG PYTHON_IMAGE=python:3.12-slim-bookworm

FROM ${PYTHON_IMAGE} AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /build

# 只拷运行所需文件，不带 .git、文档与本机用户数据
COPY server.py sm2.py migrate_v2.py assemble_db.py ./
COPY kaogong.db.part-* ./
COPY 90-图片 ./90-图片
COPY static ./static
COPY ops ./ops

# 容器构建时自动合并五卷题库，避免把 147MB 单文件提交进 Git
RUN python assemble_db.py \
    && rm -f kaogong.db.part-*


FROM ${PYTHON_IMAGE} AS runtime

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=Asia/Shanghai \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8300 \
    KAOGONG_DATA_DIR=/data \
    KAOGONG_VAULT=/app

# tzdata：让服务器本地日期与北京时间一致（SRS 排程另已固定 UTC+8）
# 非 root 账号：固定 UID/GID 10001，不依赖宿主机用户名
RUN apt-get update \
    && apt-get install -y --no-install-recommends tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 kaogong \
    && useradd --uid 10001 --gid 10001 --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin kaogong \
    && mkdir -p /app /data \
    && chown kaogong:kaogong /data \
    && chmod 0750 /data

WORKDIR /app

# --chown=0:0：应用代码与题库归 root 所有、只读；容器进程只有 /data 可写
COPY --from=builder --chown=0:0 /build/ /app/

USER 10001:10001

EXPOSE 8300
VOLUME ["/data"]

# 首页可访问 = 服务已通过启动预热；首次冷启动较慢，start-period 给足 3 分钟
HEALTHCHECK --interval=30s --timeout=5s --start-period=180s --retries=5 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8300/', timeout=4).read()"]

CMD ["python", "-u", "server.py"]
