#!/usr/bin/env bash
#
# LNMP 交互式环境生成器
#
# 根据系统架构与用户选择（启用的组件、开发/生产环境），
# 生成 docker-compose.yml 以及 nginx / php-fpm / mysql / postgresql 的配置文件，
# 便于不同环境快速拉起一套 LNMP 栈。
#
# 用法:
#   ./init.sh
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

# 根据版本返回 php-fpm 镜像
php_image() {
  local ver="$1"
  if [ -n "$REG_PREFIX" ]; then
    echo "${REG_PREFIX}:php${ver}"
  else
    echo "holmesian/php${ver}-fpm:latest"
  fi
}

# 根据版本返回本地构建目录（main 上为 php8-fpm，arm 分支上为 php8-arm）
php_build_dir() {
  case "$1" in
    5) echo "php5-fpm" ;;
    7) echo "php7-fpm" ;;
    8) [ -d php8-fpm ] && echo "php8-fpm" || echo "php8-arm" ;;
  esac
}

# ---------- 3. 选择 PHP 版本 ----------
echo
echo "请选择要启用的 PHP 版本（可多选，逗号分隔，例如 5,7,8；默认 7）:"
echo "  5) php5-fpm   7) php7-fpm   8) php8-fpm"
read -r -p "PHP 版本: " PHP_INPUT
PHP_INPUT="${PHP_INPUT:-7}"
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
[ ${#PHP_SEL[@]} -eq 0 ] && PHP_SEL=("7")
PRIMARY_PHP="php${PHP_SEL[0]}-fpm"
echo "已选 PHP 版本: ${PHP_SEL[*]}  (主版本: ${PRIMARY_PHP})"

# ---------- 4. 选择组件 ----------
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
confirm "启用 mysql ？ [Y/n]: " y && MYSQL=1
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
  echo "version: \"3\""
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
  img="$(php_image "$v")"
  svc="php${v}-fpm"
cat >> "$OUT" <<EOF
    ${svc}:
        image: ${img}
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
          - default
EOF
done

# mysql
if [ -n "$MYSQL" ]; then
cat >> "$OUT" <<'EOF'
    mysql:
        image: mysql:5
        container_name: mysql
        hostname: mysql
        env_file:
          - .env
        volumes:
          - ${MYSQLDATA}:/var/lib/mysql/:rw
          - ./etc/my.cnf:/etc/mysql/mysql.conf.d/my.cnf:rw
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
cat >> "$OUT" <<'EOF'
    postgresql:
        image: postgres:16
        container_name: postgresql
        hostname: postgresql
        env_file:
          - .env
        volumes:
          - ${PGDATA}:/var/lib/postgresql/data/:rw
          - ./etc/postgresql.conf:/etc/postgresql/postgresql.conf:ro
EOF
  [ "$ENV" = "dev" ] && cat >> "$OUT" <<'EOF'
        ports:
          - "5432:5432"
EOF
cat >> "$OUT" <<'EOF'
        restart: always
        environment:
          POSTGRES_PASSWORD: ${PGPASWD:-123456}
          TZ: "Asia/Shanghai"
        networks:
          - default
EOF
fi

# redis
if [ -n "$REDIS" ]; then
cat >> "$OUT" <<'EOF'
    redis_db:
        image: redis:6-alpine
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

# nginx 站点配置（始终重新生成）
cat > etc/nginx/conf.d/default.conf <<EOF
server {
    listen 80;
    server_name _;
    root /www;
    index index.php index.html index.htm;

    location / {
        try_files \$uri \$uri/ /index.php\$is_args\$args;
    }

    location ~* \.php\$ {
        fastcgi_pass ${PRIMARY_PHP}:9000;
        include fastcgi_params;
        fastcgi_index index.php;
    }
}
EOF

# postgresql 配置（始终重新生成）
{
  echo "listen_addresses = '*'"
  echo "port = 5432"
  echo "max_connections = 100"
  echo "shared_buffers = 128MB"
  if [ "$ENV" = "dev" ]; then
    echo "log_min_duration_statement = 0"
    echo "logging_collector = on"
  fi
} > etc/postgresql.conf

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
if [ ! -f etc/my.cnf ]; then
  cp /dev/null etc/my.cnf 2>/dev/null || true
  echo "请补充 etc/my.cnf（可参考 docker-compose.yml.sample 中的说明）"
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
if [ -n "$REG_PREFIX" ]; then
  echo "构建并推送 php-fpm 镜像到 CNB 制品库:"
  for v in "${PHP_SEL[@]}"; do
    echo "  ./build.sh $(php_build_dir "$v") php${v}"
  done
else
  echo "php-fpm 使用 holmesian/* 公共镜像，可直接启动；"
  echo "如需推送到自己的 CNB 制品库，在 CNB 流水线中运行 ./build.sh <目录> <版本> 即可。"
fi
echo
echo "启动命令: docker-compose up -d"
