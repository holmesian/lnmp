FROM php:7.4-fpm

LABEL maintainer="Holmesian <i@holmesian.org>"

#  设置时区
ENV TZ=Asia/Shanghai
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone

# 默认切到国内镜像：部分网络下官方 deb.debian.org 不可达，apt 会长时间挂起。
# 需要使用官方源: docker build --build-arg APT_MIRROR=deb.debian.org ./php7-fpm
ARG APT_MIRROR=mirrors.aliyun.com
RUN set -eux; \
    for f in /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list; do \
        [ -f "$f" ] || continue; \
        sed -i "s|deb.debian.org|${APT_MIRROR}|g; s|security.debian.org|${APT_MIRROR}|g" "$f"; \
        echo "==> 已切换 APT 源: $f -> ${APT_MIRROR}"; \
    done

# ---------------------------------------------------------------------------
# PHP2Shell（CVE-2026-109618 / CVE-2026-109619）修复：7.4 已停止维护，官方不发新版，
# 但给了源码补丁（php-src 712e60f9ed）。漏洞在引擎里（Zend 内存分配失败出口、
# 请求结束时的状态复位），装扩展/改 ini 都堵不住，故此处从官方源码重编译内核。
#
#   源码: php.net 官方 php-7.4.33.tar.xz，SHA256 与 php.net 公布值一致（构建期校验）
#   补丁: patches/php-7.4.33-CVE-2026-109618-109619-official-712e60f9ed.patch
#         即官方补丁原文，取自 https://github.com/Qsnh/php2shell-fixed
#
# 行为变化（官方补丁同款，业务需知）：
#   - 内存超限 / 分配溢出时 worker 直接 _exit(1)，不再走 Fatal error 回调，
#     register_shutdown_function、输出缓冲回调不再执行；错误进 php-fpm 日志，
#     需 catch_workers_output = yes 才看得到
#   - session.upload_progress 功能被关闭
#   - 新增 max_multipart_body_parts（默认 max_input_vars + max_file_uploads）
#   - multipart 分段头只保留 Content-Disposition / Content-Type

# configure 期构建依赖（EAS-8371）：build-php-src.sh 只负责取源码 + 打补丁 + 编译，
# 不装任何 apt 依赖；而下方扩展段的 apt 安装排在源码重建【之后】，configure 会先因缺
# 头文件中途失败（实测第一道坎：xml2-config not found）。故在重建 RUN 之前单列一段。
#
# php7 保持 libssl-dev（OpenSSL 1.1）：7.4 的 ext/openssl 支持 1.1，勿换成 1.0。
# libonig-dev 是 7.x mbstring 的必需项；libargon2-dev 对应 --with-password-argon2。
#
# 先删 debian-security 源行（与下方扩展段同一处理）：国内镜像站该目录的 deb11uX 更新包
# 实测 404，留着会让 apt-get install 直接 exit 100。
RUN sed -i '/debian-security/d' /etc/apt/sources.list \
    && echo 'APT::Get::AllowUnauthenticated "true";' > /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowDowngradeToInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::Check-Valid-Until "false";' >> /etc/apt/apt.conf.d/99allow \
    && apt-get update \
    && apt-get install -y --no-install-recommends --allow-unauthenticated \
        libxml2-dev libcurl4-openssl-dev libssl-dev libedit-dev libsodium-dev \
        libsqlite3-dev zlib1g-dev libmhash-dev libargon2-dev libonig-dev \
    && rm -r /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 构建上下文是仓库根（见 build.sh），故补丁路径带目录前缀
COPY build-php-src.sh /tmp/build-php-src.sh
COPY php7-fpm/patches/php-7.4.33-CVE-2026-109618-109619-official-712e60f9ed.patch /tmp/

RUN bash /tmp/build-php-src.sh 7.4.33 /tmp/php-7.4.33-CVE-2026-109618-109619-official-712e60f9ed.patch \
      924846abf93bc613815c55dd3f5809377813ac62a9ec4eb3778675b82a27b927 \
    && rm -f /tmp/build-php-src.sh /tmp/php-7.4.33-CVE-2026-109618-109619-official-712e60f9ed.patch

#  更新安装依赖包和PHP核心拓展 remove zlibc
# mcrypt / redis 走 get 直链装原钉版本（EAS-8371 ARM 交付时发现并修复）：版本 REST
# 元数据已下线（redis-5.1.1 报 does not have REST info xml，amd64/arm64 两架构同败），
# 但 tarball 直链仍可用；imagick 不钉版本（稳定通道 REST 正常，自动取兼容最新）。
#
# 一次 pecl install 带多个包名是无效写法：只有第一个参数被当作包，
# 其余直接丢弃 —— 表现为 redis.so 根本没编译出来，后面的
# docker-php-ext-enable redis 报 "error: 'redis' does not exist"（构建 exit 1）。
# 故拆成逐个安装（CI 修复）。
RUN sed -i '/debian-security/d' /etc/apt/sources.list \
    && echo 'APT::Get::AllowUnauthenticated "true";' > /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowDowngradeToInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::Check-Valid-Until "false";' >> /etc/apt/apt.conf.d/99allow \
    && apt-get update  \
    && apt-get install -y --no-install-recommends --allow-unauthenticated git libbz2-dev libmagickwand-dev libmcrypt-dev zlib1g-dev libpq-dev libzip-dev libfreetype6-dev libjpeg62-turbo-dev libwebp-dev libjpeg-dev libpng-dev libicu-dev \
    && cd /usr/local/bin/ \
    && docker-php-source extract \
    && docker-php-ext-configure gd --with-freetype=/usr/include/ --with-jpeg=/usr/include/ \
    && docker-php-ext-configure zip \
    && docker-php-ext-configure opcache --enable-opcache \
    && docker-php-ext-install -j$(nproc) gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl \
    && pecl install imagick \
    && pecl install https://pecl.php.net/get/mcrypt-1.0.3.tgz \
    && pecl install https://pecl.php.net/get/redis-5.1.1.tgz \
    && docker-php-ext-enable gd imagick mcrypt redis \
    # 不再 apt-get upgrade（EAS-8371 双架构）：arm64 那份走 QEMU 模拟，upgrade 会升到
    # libc-bin，其 post-install 脚本在模拟层直接段错误（qemu: uncaught target signal 11
    # → dpkg error → exit 100），整条构建挂掉；且构建层里做全量 upgrade 本身不可复现
    # （同一 Dockerfile 隔天产物就不同），需要新包应升基础镜像 tag。php5 本就没有这一步。
    && apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    && rm -r /var/lib/apt/lists/*

# Donwload and install composer
RUN curl -sSL "https://getcomposer.org/installer" | php \
        && chmod +x composer.phar \
		&& mv composer.phar /usr/local/bin/composer \
        && composer config -g repo.packagist composer https://mirrors.aliyun.com/composer/

# 构建期自检（「落位即判死」）：补丁在编译期校验过一次，这里再从运行中的二进制侧
# 确认版本与关键扩展都在，避免「编出来但不是补丁后的那份」悄悄上线。
RUN php -v | head -1 | grep -q "PHP 7.4.33" \
    && php -m | grep -qi '^redis$' \
    && php -m | grep -qi '^mcrypt$' \
    && php -m | grep -qi '^gd$' \
    && php-fpm -v | head -1 | grep -q "PHP 7.4.33"

WORKDIR /www
RUN usermod -u 1000 www-data
