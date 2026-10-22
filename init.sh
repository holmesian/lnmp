#!/usr/bin/env bash
#
# LNMP 交互式环境生成器
#
# 根据系统架构与用户选择（启用的 PHP 版本、组件、开发/生产环境），
# 生成 docker-compose.yml 以及 nginx / php-fpm / mysql / postgresql 的配置文件，
# 便于不同环境快速拉起一套 LNMP 栈。
#
# 用法:
#   ./init.sh
#
# 说明:
#   - 本仓库为【单分支统一】结构：php8-fpm 目录同时用于 amd64 / arm64，
#     构建时的目标架构由 build.sh 按当前机器架构决定。
#   - 默认栈为 nginx + php8-fpm + postgresql + redis（mysql 为可选组件，默认关闭）。
#
set -euo pipefail

# 切到脚本所在目录，保证相对路径正确
cd "$(dirname "$0")"

echo "=================================================="
echo " LNMP 环境生成器 (docker-compose + 配置)"
echo "=================================================="

# ---------- 1. 架构检测 ----------
ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64)  PLATFORM="linux/amd64" ;;
  aarch64|arm64) PLATFORM="linux/arm64" ;;
  *)             PLATFORM="linux/amd64" ;;
esac
echo "检测到系统架构: $ARCH_RAW  ->  目标平台: $PLATFORM"

# ---------- 2. 镜像前缀 (CNB 制品库 或 公共镜像) ----------
if [ -n "${CNB_DOCKER_REGISTRY:-}" ] && [ -n "${CNB_REPO_SLUG_LOWERCASE:-}" ]; then
  REG_PREFIX="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"
  echo "使用 CNB 制品库镜像前缀: $REG_PREFIX"
else
  REG_PREFIX=""
  echo "未检测到 CNB 环境变量，php-fpm 默认使用 holmesian/* 公共镜像"
fi

# 返回 php-fpm 镜像【在 compose 中的表达式】（延迟到 compose 读取 .env 时求值，
# 这样 .env 里的 PHP5_IMAGE / PHP7_IMAGE / PHP8_IMAGE 才会生效）。
# 用途：本地 arm64 自建镜像单独打标签（如 holmesian/php8-fpm:arm64），
# 避免与 Docker Hub 上 amd64 的 holmesian/php8-fpm:latest 混淆。
php_image_expr() {
  local ver="$1"
  if [ -n "$REG_PREFIX" ]; then
    printf '${PHP%s_IMAGE:-%s:php%s}' "$ver" "$REG_PREFIX" "$ver"
  else
    printf '${PHP%s_IMAGE:-holmesian/php%s-fpm:latest}' "$ver" "$ver"
  fi
}

# 返回 postgresql 镜像【在 compose 中的表达式】：默认走本仓库 postgres16/ 构建推送的
# docker.cnb.cool/doc5/lnmp:postgres16（见 build.sh；内置 pgvector + postgresql.conf，
# EAS-8371 迁移），PG16_IMAGE 可覆盖。
pg_image_expr() {
  if [ -n "$REG_PREFIX" ]; then
    printf '${PG16_IMAGE:-%s:postgres16}' "$REG_PREFIX"
  else
    printf '${PG16_IMAGE:-docker.cnb.cool/doc5/lnmp:postgres16}'
  fi
}

# 根据版本返回本地构建目录（单分支统一后 php8 只有一个目录）
php_build_dir() {
  case "$1" in
    5) echo "php5-fpm" ;;
    7) echo "php7-fpm" ;;
    8) echo "php8-fpm" ;;
  esac
}

# ---------- 3. 选择 PHP 版本 ----------
echo
echo "请选择要启用的 PHP 版本（可多选，逗号分隔，例如 7,8；默认 8）:"
echo "  5) php5-fpm   7) php7-fpm   8) php8-fpm"
read -r -p "PHP 版本: " PHP_INPUT
PHP_INPUT="${PHP_INPUT:-8}"
PHP_SEL=()
IFS=',' read -ra _TMP <<< "$PHP_INPUT"
for v in "${_TMP[@]}"; do
  v="$(echo "$v" | tr -d ' ')"
  case "$v" in
    5|php5) PHP_SEL+=("5") ;;
    7|php7) PHP_SEL+=("7") ;;
    8|php8) PHP_SEL+=("8") ;;
    *) echo "  跳过未知版本: $v" ;;
  esac
done
[ ${#PHP_SEL[@]} -eq 0 ] && PHP_SEL=("8")
PRIMARY_PHP="php${PHP_SEL[0]}-fpm"
echo "已选 PHP 版本: ${PHP_SEL[*]}  (主版本: ${PRIMARY_PHP})"

# ---------- 4. 选择组件 ----------
# confirm(): 用法 confirm "提示" <默认值 y|n>
confirm() {
  local prompt="$1" default="$2" resp
  read -r -p "$prompt" resp
  resp="$(echo "${resp:-$default}" | tr '[:upper:]' '[:lower:]')"
  case "$resp" in
    y|yes) return 0 ;;
    n|no) return 1 ;;
    *) [ "$default" = "y" ] && return 0 || return 1 ;;
  esac
}
echo
NGINX="" MYSQL="" PG="" REDIS=""
confirm "启用 nginx ？ [Y/n]: " y && NGINX=1
# mysql 为可选组件，默认关闭（当前默认栈使用 postgresql）
confirm "启用 mysql ？（可选，默认否） [y/N]: " n && MYSQL=1
confirm "启用 postgresql ？ [Y/n]: " y && PG=1
confirm "启用 redis ？ [Y/n]: " y && REDIS=1

# ---------- 5. 选择环境 ----------
echo
read -r -p "运行环境 (dev 开发 / prod 生产) [dev]: " ENV
ENV="$(echo "${ENV:-dev}" | tr '[:upper:]' '[:lower:]')"
[ "$ENV" = "prod" ] || ENV="dev"
echo "运行环境: $ENV"

# ---------- 6. 生成 docker-compose.yml ----------
OUT="docker-compose.yml"
{
  echo "# 由 init.sh 自动生成，已加入 .gitignore，请勿手动修改"
  echo "# 架构: $PLATFORM   环境: $ENV   主 PHP: ${PRIMARY_PHP}"
  echo "services:"
} > "$OUT"

# nginx
if [ -n "$NGINX" ]; then
cat >> "$OUT" <<EOF
    nginx:
        image: nginx:stable-alpine
        container_name: nginx
        env_file:
          - .env
        ports:
          - mode: host
            protocol: tcp
            published: \${NGINXPORT:-80}
            target: 80
        volumes:
          - \${WWWROOT}:/www/:rw
          - \${LOGROOT:-/.}:/var/log/nginx/:rw
          - ./etc/nginx:/etc/nginx:rw
        environment:
          TZ: "Asia/Shanghai"
        restart: always
        networks:
          - default
EOF
fi

# php-fpm (每个选中版本一个服务)
for v in "${PHP_SEL[@]}"; do
  img_expr="$(php_image_expr "$v")"
  svc="php${v}-fpm"
  bdir="$(php_build_dir "$v")"
  # 主版本额外挂 php-fpm 别名：站点配置里沿用 fastcgi_pass php-fpm:9000 即可，
  # 切换 PHP 版本时无需改动任何 nginx 配置
  if [ "$svc" = "$PRIMARY_PHP" ]; then
    aliases="              - ${svc}
              - php-fpm"
  else
    aliases="              - ${svc}"
  fi
cat >> "$OUT" <<EOF
    ${svc}:
        image: ${img_expr}
EOF
  # 本地（非 CNB 制品库场景）附带 build 上下文：
  # docker compose up -d --build 即可按当前架构（含 Apple Silicon arm64）本地构建
  if [ -z "$REG_PREFIX" ] && [ -d "$bdir" ]; then
cat >> "$OUT" <<EOF
        build:
          context: ./${bdir}
EOF
  fi
cat >> "$OUT" <<EOF
        container_name: ${svc}
        hostname: ${svc}
        env_file:
          - .env
        volumes:
          - \${WWWROOT}:/www/:rw
          - \${LOGROOT:-/.}:/var/log/php/:rw
          - ./etc/php/php.ini:/usr/local/etc/php/php.ini:rw
          - ./etc/php/php-fpm.d/www.conf:/usr/local/etc/php-fpm.d/www.conf:rw
        restart: always
        environment:
          TZ: "Asia/Shanghai"
        cap_add:
          - SYS_PTRACE
        networks:
          default:
            aliases:
${aliases}
EOF
done

# mysql (可选组件，默认关闭)
if [ -n "$MYSQL" ]; then
cat >> "$OUT" <<'EOF'
    mysql:
        image: mysql:8.0
        container_name: mysql
        hostname: mysql
        env_file:
          - .env
        volumes:
          - ${MYSQLDATA}:/var/lib/mysql/:rw
          - ./etc/my.cnf:/etc/mysql/conf.d/my.cnf:ro
EOF
  [ "$ENV" = "dev" ] && cat >> "$OUT" <<'EOF'
        ports:
          - "${MYSQLPORT:-3306}:3306"
EOF
cat >> "$OUT" <<'EOF'
        restart: always
        environment:
          MYSQL_ROOT_PASSWORD: ${MYSQLPASWD:-123456}
          TZ: "Asia/Shanghai"
        networks:
          - default
EOF
fi

# postgresql
if [ -n "$PG" ]; then
  pg_img_expr="$(pg_image_expr)"
cat >> "$OUT" <<EOF
    postgresql:
        image: ${pg_img_expr}
EOF
  # 本地（非 CNB 制品库场景）附带 build 上下文：
  # docker compose up -d --build 即可按当前架构本地构建 postgres16 镜像
  if [ -z "$REG_PREFIX" ] && [ -d "postgres16" ]; then
cat >> "$OUT" <<EOF
        build:
          context: ./postgres16
EOF
  fi
cat >> "$OUT" <<'EOF'
        container_name: postgresql
        hostname: postgresql
        env_file:
          - .env
        volumes:
          - ${PGDATA}:/var/lib/postgresql/data/:rw
        # 通过 -c 覆盖服务端参数。注意：command 会整体取代镜像 CMD（含内置的
        # -c config_file），故下列 -c 即本栈最终生效值；单独 docker run 本镜像时
        # 才走镜像内置 postgresql.conf。
        # 注意：不要把配置文件挂到 /etc/postgresql/postgresql.conf —— 该路径的文件由
        # 镜像构建期 COPY 写入（官方 postgres 镜像是源码构建 /usr/local/pgsql，不读
        # Debian 打包路径，那个挂载不会生效），挂载只会把它盖掉。
        command:
          - postgres
          - -c
          - listen_addresses=*
          - -c
          - max_connections=100
          - -c
          - shared_buffers=128MB
EOF
  [ "$ENV" = "dev" ] && cat >> "$OUT" <<'EOF'
          # dev: 记录所有语句及其耗时，便于排查（日志走 stderr，docker logs 可直接看）
          - -c
          - log_min_duration_statement=0
EOF
  [ "$ENV" = "dev" ] && cat >> "$OUT" <<'EOF'
        ports:
          - "${PGPORT:-5432}:5432"
EOF
cat >> "$OUT" <<'EOF'
        restart: always
        environment:
          POSTGRES_PASSWORD: ${PGPASWD:-123456}
          POSTGRES_INITDB_ARGS: "--encoding=UTF8 --locale=C"
          TZ: "Asia/Shanghai"
        networks:
          - default
EOF
fi

# redis
if [ -n "$REDIS" ]; then
cat >> "$OUT" <<'EOF'
    redis_db:
        image: redis:7-alpine
        container_name: redis_db
        hostname: redis_db
        restart: always
        environment:
          TZ: "Asia/Shanghai"
EOF
  [ "$ENV" = "dev" ] && cat >> "$OUT" <<'EOF'
        ports:
          - "6379:6379"
EOF
cat >> "$OUT" <<'EOF'
        networks:
          - default
EOF
fi

# networks
cat >> "$OUT" <<'EOF'

networks:
  default:
    driver:
      bridge
EOF

# ---------- 7. 生成配置文件 ----------
mkdir -p etc/nginx/conf.d etc/php/php-fpm.d

# 兜底默认站点定义在 etc/nginx/nginx.conf 里（server_name _ + try_files + php-fpm 别名），
# 这里不再生成 conf.d/default.conf —— 两个 server_name _ 会触发 nginx 告警
# conflicting server name "_" on 0.0.0.0:80, ignored。
# 站点配置 ty.conf / typecho.conf 纳入版本管理，init.sh 不触碰。
# 清理历史版本生成过的 default.conf（若存在）
if [ -f etc/nginx/conf.d/default.conf ]; then
  rm -f etc/nginx/conf.d/default.conf
  echo "已移除历史生成的 etc/nginx/conf.d/default.conf（默认站点改由 nginx.conf 提供）"
fi

# postgresql 参数直接在 docker-compose.yml 中用 `command: -c xxx=yyy` 覆盖，
# 不生成独立配置文件（详见 compose 中 postgresql 服务上的注释）

# php-fpm 配置：按运行环境由「公共 base + 环境差异化」生成
# $1=公共模板(base)  $2=环境差异化模板(dev/prod)  $3=输出文件
gen_from_env() {
  local base="$1" diff="$2" out="$3"
  if [ ! -f "$base" ]; then
    echo "警告: 缺少公共模板 ${base}，跳过生成 ${out}" >&2
    return 0
  fi
  # 首次生成前备份可能存在的手写配置
  if [ -f "$out" ] && [ ! -f "${out}.bak" ]; then
    cp "$out" "${out}.bak"
    echo "已备份原有 $(basename "$out") 到 ${out}.bak"
  fi
  {
    echo "; 由 init.sh 自动生成 (${ENV} 环境)，请勿手动修改"
    echo "; 需要调整请编辑 $(basename "$base") 或 $(basename "$diff") 后重新运行 ./init.sh"
    echo
    cat "$base"
    if [ -f "$diff" ]; then
      echo
      cat "$diff"
    else
      echo "警告: 缺少环境配置模板 ${diff}" >&2
    fi
  } > "$out"
}

gen_from_env etc/php/php.ini.base "etc/php/php.ini.${ENV}" etc/php/php.ini
gen_from_env etc/php/php-fpm.d/www.conf.base "etc/php/php-fpm.d/www.conf.${ENV}" etc/php/php-fpm.d/www.conf
echo "已按 ${ENV} 环境生成 etc/php/php.ini 与 etc/php/php-fpm.d/www.conf"

if [ -n "$MYSQL" ] && [ ! -f etc/my.cnf ]; then
  echo "提示: 已启用 mysql，但缺少 etc/my.cnf（挂载到 /etc/mysql/conf.d/my.cnf），可按需补充"
fi

# .env
if [ ! -f .env ]; then
  cp .env.sample .env
  echo "已根据 .env.sample 生成 .env（请按需修改路径与密码）"
fi

# ---------- 8. 输出下一步指引 ----------
echo
echo "=================================================="
echo "已生成: docker-compose.yml (环境=$ENV, 架构=$PLATFORM)"
echo "已选 PHP: ${PHP_SEL[*]}  主服务: ${PRIMARY_PHP}"
echo "组件: nginx=${NGINX:-否} mysql=${MYSQL:-否} postgresql=${PG:-否} redis=${REDIS:-否}"
echo "=================================================="
echo "启动命令: docker compose up -d"
if [ -n "$REG_PREFIX" ]; then
  echo
  echo "php-fpm 使用 CNB 制品库镜像，请先构建并推送:"
  for v in "${PHP_SEL[@]}"; do
    echo "  ./build.sh $(php_build_dir "$v") php${v}"
  done
  if [ -n "$PG" ]; then
    echo "  ./build.sh postgres16 postgres16"
  fi
else
  echo "本地使用 docker-compose 的 build 段落按当前架构构建（Apple Silicon 为 arm64）；"
  echo "如需推送到 CNB 制品库，在 CNB 流水线中运行 ./build.sh 即可。"
fi
echo
echo "切换运行环境（dev <-> prod）重新执行 ./init.sh 并选择对应环境即可。"
