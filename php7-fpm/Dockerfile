FROM php:7.4-fpm

LABEL maintainer="Holmesian <i@holmesian.org>"


#  设置时区
ENV TZ=Asia/Shanghai
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone 
# 国内网络增加下列
# 默认切到国内镜像：部分网络下官方 deb.debian.org 不可达，apt 会长时间挂起。
# 需要使用官方源: docker build --build-arg APT_MIRROR=deb.debian.org ./php7-fpm
ARG APT_MIRROR=mirrors.aliyun.com
RUN set -eux; \
    for f in /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list; do \
        [ -f "$f" ] || continue; \
        sed -i "s|deb.debian.org|${APT_MIRROR}|g; s|security.debian.org|${APT_MIRROR}|g" "$f"; \
        echo "==> 已切换 APT 源: $f -> ${APT_MIRROR}"; \
    done

# WORKDIR /www
#COPY . .
#RUN mv /etc/apt/sources.list /etc/apt/sources.list.bak && mv sources.list /etc/apt/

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
    && apt-get upgrade -y --allow-unauthenticated \
    && apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    && rm -r /var/lib/apt/lists/*
        

# Donwload and install composer
RUN curl -sSL "https://getcomposer.org/installer" | php \
        && chmod +x composer.phar \
		&& mv composer.phar /usr/local/bin/composer \
        && composer config -g repo.packagist composer https://packagist.phpcomposer.com 

WORKDIR /www
RUN usermod -u 1000 www-data
