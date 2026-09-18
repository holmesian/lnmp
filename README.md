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
- `php8-fpm` 默认基于 `php:8.4-fpm`（Debian trixie），可用 `--build-arg PHP_VERSION=8.2` / `8.5` 覆盖为其它 8.x 版本。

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
- **按所选运行环境生成 `etc/php/php.ini` 与 `etc/php/php-fpm.d/www.conf`**；
- 在 CNB 环境中将 php-fpm 镜像指向 `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:php<版本>`，并提示对应的 `./build.sh` 构建命令。

生成完成后执行：

    docker-compose up -d

切换运行环境（dev <-> prod）重新执行 `./init.sh` 并选择对应环境即可。

# PHP 配置模板（dev / prod）

`etc/php` 下的配置采用「**公共模板 + 环境差异化**」的方式，由 `init.sh` 按所选环境生成：

源模板（纳入版本管理，需要调参请改这里）：

    etc/php/
      php.ini.base                      # 各环境共用的基础配置（原 php.ini）
      php.ini.dev / php.ini.prod        # 环境差异化配置
      php-fpm.d/www.conf.base           # php-fpm 进程池基础配置（原 www.conf）
      php-fpm.d/www.conf.dev / .prod    # 环境差异化配置

生成结果（已加入 `.gitignore`，请勿手改）：

    etc/php/php.ini
    etc/php/php-fpm.d/www.conf

生成规则：`base` + 对应环境的差异化文件，后出现的指令覆盖 `base` 中的同名取值；
首次生成时会把已存在的同名文件备份为 `*.bak`。

主要差异：

| 参数 | dev | prod |
|------|-----|------|
| display_errors / display_startup_errors | On | Off |
| error_reporting | E_ALL | E_ALL & ~E_DEPRECATED & ~E_STRICT |
| error_log | /dev/stderr（docker logs 直接可见） | /var/log/php/php_errors.log（持久化到 LOGROOT） |
| memory_limit | -1 | 128M |
| max_execution_time / max_input_time | 7200 / -1 | 600 / 610 |
| zend.assertions | 1 | -1 |
| expose_php | On | Off |
| opcache.validate_timestamps | 1（改代码即时生效） | 0（需重载 php-fpm 才生效） |
| opcache.memory_consumption | 128M | 256M |
| disable_functions | 不限制 | exec/passthru/system 等 |
| pm.max_children | 10 | 50 |
| pm.max_requests | 0（不回收，便于断点调试） | 1000（回收防内存泄漏） |
| request_terminate_timeout | 未设置 | 120s |
| clear_env | no（保留环境变量） | yes（清理环境变量） |
| php_flag[display_errors] | on | off（不可被 ini_set 覆盖） |

注意事项：

- `LOGROOT`：slowlog 写入容器内的 `/var/log/php/`，compose 会把 `.env` 中的 `LOGROOT`
  挂载到该目录，请确保其指向存在的宿主机目录，否则 php-fpm 因无法创建 slowlog 会启动失败。
- 生产环境 `opcache.validate_timestamps = 0`，发布新代码后需要重载 php-fpm：

        docker-compose exec php7-fpm kill -USR2 1

- php-fpm 需监听 `0.0.0.0:9000`（已在 `www.conf.base` 中设置）：nginx 是独立容器，
  监听 `127.0.0.1` 会导致访问 PHP 时 nginx 返回 502 Bad Gateway。


