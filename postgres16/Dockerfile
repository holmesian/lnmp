# PostgreSQL 容器镜像：把 postgresql.conf 烘进镜像内（EAS-8371 自 DataStation 迁移）
#
# 来源：DataStation 仓库 .cnb/postgres/postgres-image.Dockerfile + .cnb/postgres/postgresql.conf
# （EAS-2952 立、EAS-6862/EAS-6885 演进），逐句迁移、语义未变；仅按本仓库结构改写
# context 路径语义：本仓库中构建 context 即本目录（postgres16/），postgresql.conf 与
# 本文件同目录，故 COPY 行保持「同目录相对路径」不变。
#
# 为什么用镜像内 COPY 而不是挂载：本仓库与 DataStation 同为 sibling docker daemon 场景，
# `docker run -v <src>:<dst>` 的 src 在 daemon 宿主上解析，而仓库内的 conf 只存在于
# 构建 / 流水线容器里，bind mount 行不通；`docker build` 的 context 由客户端打包上送，
# 故改用镜像内 COPY。官方 postgres 镜像本身也不读 /etc/postgresql/postgresql.conf
# （源码构建于 /usr/local/pgsql），该路径由本镜像的 CMD 以 -c config_file 显式启用。
#
# tag 规则：目录名即 tag —— postgres16 -> docker.cnb.cool/doc5/lnmp:postgres16，
# 与 docker-compose.yml.sample 的 ${PG16_IMAGE:-...} 默认取值一致（build.sh tag_from_dir）。
#
# 仅开发环境运行时定义，见 DataStation ADR-0044；生产服务运行时不归本仓库，
# POSTGRES_* 由部署侧注入。
FROM postgres:16

# EAS-6862 / P0：在 PG 服务端镜像内安装 pgvector 扩展（扩展启用本身仍走迁移，见
# DataStation server/migrations/20261010_eas6862_pgvector_embedding_migration.php，
# ADR-0101 受控 bootstrap，不因镜像内置而硬编码）。PGDG apt 源由官方密钥签名。
# EAS-6885 修正 EAS-6862 引入、仅在 CI build（buildkit 无 /dev/tty）才暴露的缺陷：
# 原 `curl … | gpg --dearmor` 在 buildkit 下因 gpg 打不开 /dev/tty 而断管，导致 pgvector 安装失败。
# 改为直接下载 armored key，apt 的 signed-by 直接吃 .asc（bookworm 支持），整条 RUN 不再碰 gpg/tty；
# pgvector 安装语义（PGDG 源 + postgresql-16-pgvector）与 ADR-0101（扩展启用走迁移）均不变。
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates lsb-release \
 && install -d /usr/share/postgresql-common/pgdg \
 && curl -sSL https://www.postgresql.org/media/keys/ACCC4CF8.asc -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
 && echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt $(lsb_release -sc)-pgdg main" > /etc/apt/sources.list.d/pgdg.list \
 && apt-get update && apt-get install -y --no-install-recommends postgresql-16-pgvector \
 && rm -rf /var/lib/apt/lists/*

COPY postgresql.conf /etc/postgresql/postgresql.conf

# 构建期自检（「落位即判死」，与 php8 的 poppler / 扩展自检同范式）：pgvector 与配置文件
# 缺了在运行期只会表现为「CREATE EXTENSION vector 失败」或「参数不生效」，都是跑到业务
# 里才炸的隐晦故障。故此处判死：
#   - vector 的控制文件必须已被 PGDG 包装入（扩展本身仍按 ADR-0101 走迁移 CREATE EXTENSION）
#   - postgresql.conf 必须落在 CMD 指定的路径，且能读到本仓库那份的标志性指令
# arm64 侧尤其要判：pgvector 走 PGDG 源，源上没有 aarch64 的包时 apt 会静默装个空的
# postgresql-16-pgvector 依赖集合，不校验就一路绿到运行期。
# 扩展目录用 pg_config --sharedir 定位而不是写死路径：官方 postgres 镜像是源码构建，
# sharedir 在 /usr/local/share/postgresql；PGDG 的 deb 包按 Debian 布局装到
# /usr/share/postgresql/16。写死任一路径都会在另一种布局上误判失败。
RUN sharedir="$(pg_config --sharedir)"; \
    test -f "${sharedir}/extension/vector.control" \
      || { echo "FATAL: pgvector 未装入 ${sharedir}/extension（PGDG 的 postgresql-16-pgvector 缺失，arm64 需确认源上有该架构包）"; exit 1; } \
    && test -f /etc/postgresql/postgresql.conf \
      || { echo "FATAL: postgresql.conf 未落入镜像（COPY 段失败）"; exit 1; } \
    && grep -q 'log_min_duration_statement' /etc/postgresql/postgresql.conf \
      || { echo "FATAL: postgresql.conf 内容异常（不是本仓库那份）"; exit 1; } \
    && echo "[build] pgvector (${sharedir}/extension) + postgresql.conf 已就位"

# 由官方 entrypoint 透传 -c config_file 到 postgres；POSTGRES_PASSWORD / POSTGRES_USER /
# POSTGRES_DB 仍由 entrypoint 用于首次 initdb，不受 config_file 影响。
# 注意：docker-compose 的 command: 会整体取代本 CMD；本仓库 compose 模板已显式带上
# `-c config_file=/etc/postgresql/postgresql.conf`（EAS-8371），单独 docker run 本镜像时
# 则以本 CMD 生效。
CMD ["-c", "config_file=/etc/postgresql/postgresql.conf"]
