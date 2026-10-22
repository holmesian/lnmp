# PHP 版本可用 --build-arg PHP_VERSION=8.5 覆盖（已验证 8.4）
ARG PHP_VERSION=8.4
FROM php:${PHP_VERSION}-fpm

LABEL maintainer="Holmesian <i@holmesian.org>"

#  设置时区
ENV TZ=Asia/Shanghai
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone
# WORKDIR /www
#COPY . .
#RUN mv /etc/apt/sources.list /etc/apt/sources.list.bak && mv sources.list /etc/apt/

# 国内网络增加下列
# 注意：Debian trixie（php:8.4 的基底）已改用 DEB822 格式
# /etc/apt/sources.list.d/debian.sources，老式 /etc/apt/sources.list 已不存在，
# 只 sed 后者会静默不生效 —— 之前注释里的写法对 trixie 是无效的。
ARG APT_MIRROR=mirrors.aliyun.com
RUN set -eux; \
    for f in /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list; do \
        [ -f "$f" ] || continue; \
        sed -i "s|deb.debian.org|${APT_MIRROR}|g; s|security.debian.org|${APT_MIRROR}|g" "$f"; \
        echo "==> 已切换 APT 源: $f -> ${APT_MIRROR}"; \
    done; \
    cat /etc/apt/sources.list.d/debian.sources 2>/dev/null || cat /etc/apt/sources.list 2>/dev/null || true

#  更新安装依赖包和PHP核心拓展 remove zlibc
RUN apt-get update  \
    && apt-get install -y --no-install-recommends git libbz2-dev libmagickwand-dev libmcrypt-dev zlib1g-dev libpq-dev libzip-dev libfreetype6-dev libjpeg62-turbo-dev libwebp-dev libjpeg-dev libpng-dev libicu-dev poppler-utils \
    && cd /usr/local/bin/ \
    # 不再 apt-get upgrade（EAS-8371 双架构，预防项）：与 php7 同源缺陷 —— arm64 那份走
    # QEMU 模拟时，upgrade 升到 libc-bin 会让其 post-install 脚本段错误（php7 已实测：
    # qemu: uncaught target signal 11 → dpkg exit 100 → 整条构建失败）。本轮 bookworm
    # 未触发，php8 两条架构都过，属预防性清理。构建层做全量 upgrade 本身也不可复现，
    # 需要新包应升基础镜像 tag。
    && docker-php-source extract \
    && docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-configure zip \
    && docker-php-ext-configure opcache --enable-opcache \
    && docker-php-ext-install -j$(nproc) gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl \
    && docker-php-ext-enable gd  \
    && pecl install redis \
    && docker-php-ext-enable redis \
    && pecl install imagick \
    && docker-php-ext-enable imagick \
    && pecl install mongodb \
    && docker-php-ext-enable mongodb \
    && apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    && rm -r /var/lib/apt/lists/* \
    # 构建期自检（同 DataStation .cnb/Dockerfile ffmpeg「落位即判死」范式，EAS-4713）：pdftotext /
    # pdftoppm 缺失对调用方不是构建期错误，而是运行期 command not found —— PHP 侧 PDF 附件分析会
    # 静默退化 smalot 保底（server/utils/PdfParser.php 主路径 / Common/DocumentDeepParser.php 抽图）。
    # 故此处判死，不留「镜像悄悄没装 poppler-utils」的窗口。EAS-7936。
    && { pver="$(pdftotext -v 2>&1 | head -1)"; \
         case "$pver" in \
           "pdftotext version "*) echo "[build] pdftotext $(printf '%s' "$pver" | cut -d' ' -f3) 已就位" ;; \
           *) echo "FATAL: poppler-utils 未装入 php8 镜像（apt 安装段失败或被 purge --auto-remove 误删）"; exit 1 ;; \
         esac; } \
    && command -v pdftoppm >/dev/null 2>&1 \
       || { echo "FATAL: pdftoppm 未落入 php8 镜像（poppler-utils 未装全）"; exit 1; } \
    && echo "[build] pdftoppm 已就位" \
    # 构建期自检（EAS-8371，同 poppler「落位即判死」范式）：DataStation server
    # composer.json require ext-curl / ext-pdo_pgsql。ext-curl 由官方基础镜像内置
    # 编译（非 docker-php-ext-install 产物），ext-pdo_pgsql 由上方安装段装入；
    # 缺任何一个，composer install 都会以晦涩的 Problem 1 失败，故落位即判死。
    && php -m | grep -qi '^curl$' \
       || { echo "FATAL: ext-curl 未加载（基础镜像变更或 ext 安装段失败）"; exit 1; } \
    && php -m | grep -qi '^pdo_pgsql$' \
       || { echo "FATAL: ext-pdo_pgsql 未加载（docker-php-ext-install 段失败）"; exit 1; } \
    && echo "[build] ext-curl / ext-pdo_pgsql 已就位（DataStation server 依赖）"

# Donwload and install composer
# packagist 镜像走 mirrors.aliyun.com：原 packagist.phpcomposer.com 已停止同步
# （packages.json 404 实测），composer install 会静默拿到过期元数据或直接失败；
# 与 DataStation 开发镜像（.cnb/Dockerfile）同口径。EAS-8371。
RUN curl -sSL "https://getcomposer.org/installer" | php \
        && chmod +x composer.phar \
                && mv composer.phar /usr/local/bin/composer \
        && composer config -g repo.packagist composer https://mirrors.aliyun.com/composer/

WORKDIR /www
RUN usermod -u 1000 www-data