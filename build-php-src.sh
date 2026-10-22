#!/usr/bin/env bash
#
# 从 php.net 官方源码 + CVE-2026-109618/109619 补丁，重编译 php-fpm
# （php5-fpm / php7-fpm 的 Dockerfile 在源码编译阶段调用它）
#
# 为什么是「重编译」而不是「往官方镜像里装补丁」：这两个 CVE 在 PHP 引擎里
# （Zend 内存分配失败出口、请求结束时的状态复位），只能改 C 源码重编。而
# php:5.6-fpm / php:7.4-fpm 里的 /usr/local 本身就是官方镜像在当地编译出来的，
# 没有「只换内核」的路子：make install 会连带覆盖配置，扩展也得按同一套
# configure 参数重编。所以复刻官方 docker-library/php 的编译步骤，只多打补丁。
#
# 用法: bash build-php-src.sh <完整版本> <补丁文件> <源码 SHA256>
# 产物: 已安装到 /usr/local 的 php-fpm + /usr/src/php.tar.xz（供 docker-php-ext-* 用）
set -eux

PHP_VERSION="$1"
PATCH_FILE="$2"
SRC_SHA256="$3"

cd /usr/src
curl -fsSL -o "php-${PHP_VERSION}.tar.xz" "https://www.php.net/distributions/php-${PHP_VERSION}.tar.xz"
echo "${SRC_SHA256}  php-${PHP_VERSION}.tar.xz" | sha256sum -c -
tar -xJf "php-${PHP_VERSION}.tar.xz"
rm "php-${PHP_VERSION}.tar.xz"
cd "php-${PHP_VERSION}"
patch -p1 --batch --forward < "$PATCH_FILE"
# 补丁生效校验：zend_mm_safe_error_ex 是本次缓解的核心出口，两份补丁（php5 移植版 /
# php7 官方版）都会在 Zend/zend_alloc.h 里加上它；早先按 "CVE-2026-109618" 字面量校验，
# php7 官方补丁里没有这串字，补丁明明打上了却被判未应用（构建 exit 1）。
grep -q "zend_mm_safe_error_ex" Zend/zend_alloc.h || { echo "FATAL: CVE-2026 补丁未应用"; exit 1; }

# 以下是官方 docker-library/php 5.6 / 7.4 的 configure 参数，逐字照搬。
#
# 两个 ini 路径必须保留（EAS-8371）：之前省掉它们，PHP 会退回默认
# （config-file-path=/usr/local/lib、scan-dir 为空），后果是镜像内 /usr/local/etc/php/conf.d/
# 下的 docker-php-ext-*.ini 一个都不读——扩展全部不加载，且 init.sh 挂载到
# /usr/local/etc/php/php.ini 的配置也不生效。这里设的是「去哪儿找 ini」，不是烘一份 ini
# 进镜像，故与「php.ini 由 init.sh 生成后挂载」不冲突。
./configure \
    --build="$(dpkg-architecture --query DEB_BUILD_GNU_TYPE)" \
    --with-config-file-path=/usr/local/etc/php \
    --with-config-file-scan-dir=/usr/local/etc/php/conf.d \
    --with-mhash \
    --with-pic \
    --enable-ftp \
    --enable-mbstring \
    --enable-mysqlnd \
    --with-password-argon2 \
    --with-sodium=shared \
    --with-pdo-sqlite=/usr \
    --with-sqlite3=/usr \
    --with-curl \
    --with-libedit \
    --with-openssl \
    --with-zlib \
    --with-fpm-user=www-data \
    --with-fpm-group=www-data \
    --enable-fpm \
    --disable-cgi \
    --disable-phpdbg

make -j"$(nproc)"
make install

# 官方镜像后续的 docker-php-ext-* 会从 /usr/src/php.tar.xz 解源码再编扩展，
# 这里把该归档换成补丁后的源码树，扩展才与内核出自同一份代码。
# PHP 构建系统没有 `dist` 这个 target（原写法在 set -e 下直接中断，exit 2），
# 且原顺序「先 rm -rf 源码树、再 tar」即使跑通也会打空 —— 改为先打包再删树。
cd /usr/src
tar -cJf php.tar.xz "php-${PHP_VERSION}"
rm -rf "php-${PHP_VERSION}"

php -v
echo "[build] PHP ${PHP_VERSION} 已从打过 CVE-2026-109618/109619 补丁的官方源码重编译完成"
