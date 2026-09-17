# lnmp

nginx  php7-fpm/php5-fpm  mysql  redis 的 docker 开发环境

![Docker Image CI](https://github.com/holmesian/lnmp/workflows/Docker%20Image%20CI/badge.svg?branch=master)


# 使用方法

下载到本地

    git clone https://github.com/holmesian/lnmp.git

    cd lnmp

    cp .env.sample .env

根据实际情况编辑 .env

    # web文件路径
    WWWROOT=/Users/holmesian/OneDrive/Coding/www

    # log文件路径
    LOGROOT=/Users/holmesian/Downloads/log

    # WWWROOT读写模式
    # WWWROOTTYPE=cached #For MAC
    #For Win
    WWWROOTTYPE=rw  

    # mysql数据位置
    MYSQLDATA=/Users/holmesian/Docker/mysql

    # MYSQLDATA读写模式
    # MYSQLDATATYPE=delegated #For MAC
    #For Win
    MYSQLDATATYPE=rw  

    # mysql root密码  默认 123456
    # MYSQLPASWD={yourpasswd}



执行 docker-compose  (docker-compose version >= 1.27)

    docker-compose up -d
    


# 备注

    - 默认为 php7.4 ;    docker version >= 19
    
    - 将 etc\nginx 配置文件中，fastcgi_pass php-fpm:9000 修改为 fastcgi_pass php5-fpm:9000 即可使用 php5
    
    - php / php5 目录下的 Dockerfile 为镜像配置文件，可酌情修改重新编译。需调试的环境可以选择holmesian/php5-fpm:xdebug  holmesian/php7-fpm:xdebug 
    
    - etc 目录中为相应的配置文件 （nginx/mysql/php）
    
    - docker container 中的网站根目录为 /www 

# 分支与架构

- 默认分支 `main` 构建 x86/amd64 架构镜像。
- `arm` 分支构建 arm64 架构镜像，由 `build.sh` 根据当前分支自动选择目标架构。
- 各版本目录（`php5-fpm` / `php7-fpm` / `php8-fpm`，arm 分支为 `php8-arm`）下的 Dockerfile 均已内置 PostgreSQL 支持（`pdo_pgsql`、`pgsql`）。

# 构建并推送镜像

提供 `build.sh` 脚本，将对应目录下的 Dockerfile 构建为镜像并推送到 CNB 制品库。默认构建**当前架构下的全部** php-fpm 镜像：

    ./build.sh                 # 构建当前架构全部 php*-fpm 镜像（amd64: php5/php7/php8）
    ./build.sh php7-fpm        # 仅构建指定目录，tag 由目录名推导（php7-fpm -> php7）
    ./build.sh php8-fpm v1.0.0 # 指定目录并显式指定 tag

镜像地址为 `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:<tag>`，默认 tag 由目录名推导：
`php5-fpm -> php5`，`php7-fpm -> php7`，`php8-fpm`/`php8-arm -> php8`。

也可通过 CNB 流水线（`.cnb.yml`）在 push 到 `main` / `arm` 分支时自动构建并推送当前架构的全部镜像。

# 交互式生成 docker-compose 与配置

`docker-compose.yml` 由 `init.sh` 根据选择动态生成（已加入 `.gitignore`），`docker-compose.yml.sample` 为源模板。

    ./init.sh

`init.sh` 会：

- 检测系统架构（amd64 / arm64），据此选择构建平台；
- 选择启用的 PHP 版本（php5 / php7 / php8，可多选）与组件（nginx / mysql / postgresql / redis）；
- 选择开发（dev）或生产（prod）环境（prod 下数据库不对外暴露端口）；
- 生成 `docker-compose.yml`，以及 nginx 站点配置、php-fpm、mysql、postgresql 的配置文件；
- 在 CNB 环境中将 php-fpm 镜像指向 `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:php<版本>`，并提示对应的 `./build.sh` 构建命令。

生成完成后执行：

    docker-compose up -d


