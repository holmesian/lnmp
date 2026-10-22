FROM php:5.6-fpm
MAINTAINER holmesian "i@holmesian.org"

#  设置时区
ENV TZ=Asia/Shanghai
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone
# 国内网络增加下列
# RUN sed -i "s@http://deb.debian.org@http://mirrors.aliyun.com@g" /etc/apt/sources.list \
    # && sed -i "s@http://security.debian.org@http://mirrors.aliyun.com@g" /etc/apt/sources.list 
    
#从2023年4月23日起，debian9的源包地址更换至新地址
RUN sed -i "s@http://deb.debian.org@http://archive.debian.org@g" /etc/apt/sources.list \
    && sed -i "s@http://security.debian.org@http://archive.debian.org@g" /etc/apt/sources.list \
    && sed -i "s@stretch-updates@stretch@g" /etc/apt/sources.list 
	
# WORKDIR /www
#COPY . .
#RUN mv /etc/apt/sources.list /etc/apt/sources.list.bak && mv sources.list /etc/apt/

#  更新安装依赖包和PHP核心拓展
# imagick 走直链装 3.4.4（EAS-8371 ARM 交付时发现并修复）：imagick-beta 通道与其
# 版本 REST 元数据均已下线（imagick-beta info.xml 404；imagick-3.4.4 报 does not have
# REST xml，amd64/arm64 两架构同败），但 get 直链仍可用。3.4.4 是 imagick 最后一个
# 支持 PHP 5.6 的版本，与 imagick-beta 当时解析到的版本一致，镜像扩展集合不变。
#
# imagick 与 mcrypt 分两次装（CI 修复）：pecl install 只接受单个包（多参数里第一个
# 之后的全被丢弃），一次塞两个 URL 会导致 mcrypt.so 缺失、docker-php-ext-enable mcrypt
# 报错；另外 PECL 安装器不认 https:// 直链，需剥成 pecl.php.net/get/<file> 形式。
RUN echo 'APT::Get::AllowUnauthenticated "true";' > /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::AllowDowngradeToInsecureRepositories "true";' >> /etc/apt/apt.conf.d/99allow \
    && echo 'Acquire::Check-Valid-Until "false";' >> /etc/apt/apt.conf.d/99allow \
    && apt-get update --fix-missing \
    && apt-get install -y --no-install-recommends --allow-unauthenticated git libbz2-dev libmagickwand-dev libmcrypt-dev  zlib1g-dev libpq-dev libzip-dev libfreetype6-dev libjpeg62-turbo-dev libicu-dev\
    && docker-php-ext-install -j$(nproc) gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli mcrypt intl \
    && pecl install https://pecl.php.net/get/imagick-3.4.4.tgz \
    && pecl install mcrypt-1.0.3 \
    && docker-php-ext-enable imagick mcrypt \
    && docker-php-ext-configure gd --with-freetype-dir=/usr/include/ --with-jpeg-dir=/usr/include/ \
    && docker-php-ext-configure opcache --enable-opcache \
    && rm -r /var/lib/apt/lists/*
        

WORKDIR /www
RUN usermod -u 1000 www-data
