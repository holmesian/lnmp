FROM php:5.6-fpm
LABEL maintainer="Holmesian <i@holmesian.org>"

#  设置时区
ENV TZ=Asia/Shanghai
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone

# ---------------------------------------------------------------------------
# PHP2Shell（CVE-2026-109618 / CVE-2026-109619）修复：PHP 5.6 已于 2018 年停止维护，
# 官方不为它发新版，只能自己从官方源码重编译。漏洞在引擎里（Zend 内存分配失败出口、
# 请求结束时的状态复位），装扩展/改 ini 都堵不住，故此处重编译内核。
#
#   源码: php.net 官方 php-5.6.40.tar.xz，SHA256 与 php.net 公布值一致（构建期校验）
#   补丁: patches/php-5.6.40-CVE-2026-109618-109619.patch
#         来自 https://github.com/Qsnh/php2shell-fixed，由官方 7.4 补丁
#         （php-src 712e60f9ed）移植到 PHP7 之前的老引擎 —— 非官方移植，但该移植
#         已在其仓库做过 FPM 行为、扩展保留、回滚与回归对比测试。
#
# 行为变化（官方补丁同款，业务需知）：
#   - 内存超限 / 分配溢出时 worker 直接 _exit(1)，不再走 Fatal error 回调，
#     register_shutdown_function、输出缓冲回调不再执行；错误进 php-fpm 日志，
#     需 catch_workers_output = yes 才看得到
#   - session.upload_progress 功能被关闭
#   - 新增 max_multipart_body_parts（默认 max_input_vars + max_file_uploads）
#   - multipart 分段头只保留 Content-Disposition / Content-Type
# ---------------------------------------------------------------------------
# 从 2023-04-23 起 debian9（stretch）的源改道 archive.debian.org
RUN sed -i "s@http://deb.debian.org@http://archive.debian.org@g" /etc/apt/sources.list \
    && sed -i "s@http://security.debian.org@http://archive.debian.org@g" /etc/apt/sources.list \
    && sed -i "s@stretch-updates@stretch@g" /etc/apt/sources.list

# configure 期构建依赖（EAS-8371）：build-php-src.sh 只负责取源码 + 打补丁 + 编译，
# 不装任何 apt 依赖；而下方扩展段的 apt 安装排在源码重建【之后】，configure 会先因缺
# 头文件中途失败（实测第一道坎：xml2-config not found）。故在重建 RUN 之前单列一段。
#
# php5 装 libssl1.0-dev 而非 libssl-dev：stretch 的 libssl-dev 已是 OpenSSL 1.1，
# PHP 5.6 的 ext/openssl 对 1.1 编不过（EVP_CIPHER_CTX 自 1.1 起不透明，构建报
# ext/openssl/openssl.c:5233: storage size of 'cipher_ctx' isn't known）；
# 官方 php:5.6-fpm 即基于 1.0.2 编译（镜像内 OPENSSL_VERSION_TEXT=OpenSSL 1.0.2q）。
# stretch 没有 libargon2-dev，PHP 5.6 也无 --with-password-argon2，故不装。
RUN echo 'APT::Get::AllowUnauthenticated "true";' > /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowDowngradeToInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::Check-Valid-Until "false";' >> /etc/apt/apt.conf.d/99allow \
    && apt-get update --fix-missing \
    && apt-get install -y --no-install-recommends --allow-unauthenticated \
        libxml2-dev libcurl4-openssl-dev libssl1.0-dev libedit-dev libsodium-dev \
        libsqlite3-dev zlib1g-dev libmhash-dev \
    && rm -r /var/lib/apt/lists/*

# 构建上下文是仓库根（build.sh 把 php5-fpm/php7-fpm 的上下文上提到根，为了取根目录的
# build-php-src.sh），故补丁路径要带目录前缀，写成 patches/ 会指向仓库根下不存在的目录。
COPY build-php-src.sh /tmp/build-php-src.sh
COPY php5-fpm/patches/php-5.6.40-CVE-2026-109618-109619.patch /tmp/

# 重编译内核（约 10 分钟）。补丁移植说明：5.x 是 PHP7 之前的老引擎，字符串拼接溢出在
# Zend/zend_operators.c 的 concat_function 而非 VM 内联，故无需重新生成 zend_vm_execute.h；
# 本步骤只编 php-fpm 核心，扩展在下方照旧编译。
RUN bash /tmp/build-php-src.sh 5.6.40 /tmp/php-5.6.40-CVE-2026-109618-109619.patch \
      1369a51eee3995d7fbd1c5342e5cc917760e276d561595b6052b21ace2656d1c \
    && rm -f /tmp/build-php-src.sh /tmp/php-5.6.40-CVE-2026-109618-109619.patch

#  更新安装依赖包和PHP核心拓展
# imagick 走直链装 3.4.4（EAS-8371 ARM 交付时发现并修复）：imagick-beta 通道与其
# 版本 REST 元数据均已下线（imagick-beta info.xml 404；imagick-3.4.4 报 does not have
# REST xml，amd64/arm64 两架构同败），但 get 直链仍可用。3.4.4 是 imagick 最后一个
# 支持 PHP 5.6 的版本，与 imagick-beta 当时解析到的版本一致，镜像扩展集合不变。
#
# mcrypt 不再走 pecl（EAS-8371）：pecl.php.net 上 mcrypt 的 package.xml 现声明
# requires PHP >= 7.2.0，在 5.6 上直接 `No valid packages found / install failed`
# （换 get 直链同样被这层版本校验挡住）。PHP 5.6 自带 ext/mcrypt，上方
# docker-php-ext-install 已从补丁后的源码树把它编出，扩展集合不变。
RUN echo 'APT::Get::AllowUnauthenticated "true";' > /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowDowngradeToInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::Check-Valid-Until "false";' >> /etc/apt/apt.conf.d/99allow \
    && apt-get update --fix-missing \
    && apt-get install -y --no-install-recommends --allow-unauthenticated git libbz2-dev libmagickwand-dev libmcrypt-dev zlib1g-dev libpq-dev libzip-dev libfreetype6-dev libjpeg62-turbo-dev libicu-dev \
    && docker-php-ext-install -j$(nproc) gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli mcrypt intl \
    && pecl install https://pecl.php.net/get/imagick-3.4.4.tgz \
    && docker-php-ext-enable imagick mcrypt \
    && docker-php-ext-configure gd --with-freetype-dir=/usr/include/ --with-jpeg-dir=/usr/include/ \
    && docker-php-ext-configure opcache --enable-opcache \
    && rm -r /var/lib/apt/lists/*

# 构建期自检（「落位即判死」）：漏洞补丁在构建期已校验过一次，这里再从运行中的
# 二进制侧确认——php-fpm 能起来、mcrypt/imagick 都在，避免「编出来但不是补丁后的那份」。
RUN php -v | head -1 | grep -q "PHP 5.6.40" \
    && php -m | grep -qi '^mcrypt$' \
    && php -m | grep -qi '^imagick$' \
    && php-fpm -v | head -1 | grep -q "PHP 5.6.40"

WORKDIR /www
RUN usermod -u 1000 www-data
