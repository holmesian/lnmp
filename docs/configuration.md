# 配置说明

三层结构，改哪层要清楚：

```
.env                       路径、端口、密码、镜像覆盖（不入库）
./init.sh                  交互选择，生成下面两样生成物
docker-compose.yml         ← 生成物，改它没用，重跑 init.sh 会覆盖
etc/php/php.ini            ← 生成物，由 base + dev|prod 拼接
etc/php/php-fpm.d/www.conf ← 生成物，同上
etc/nginx/**               手写配置，纳入版本库
```

## .env

从 `.env.sample` 复制。`init.sh` 在 `.env` 不存在时也会自动复制一份。

| 变量 | 必填 | 说明 |
|---|---|---|
| `WWWROOT` | 是 | 网站根目录（宿主机绝对路径），挂到容器 `/www` |
| `LOGROOT` | 是 | 日志目录，挂到 `/var/log/nginx` 与 `/var/log/php`，**必须已存在** |
| `NGINXPORT` | 否 | 默认 80 |
| `PGDATA` | 是 | PG 数据目录（宿主机绝对路径） |
| `PGPORT` | 否 | 默认 5432，仅 dev 暴露 |
| `PGPASWD` | 否 | 默认 123456 |
| `PHP5_IMAGE` / `PHP7_IMAGE` / `PHP8_IMAGE` | 否 | 覆盖对应版本 php-fpm 镜像 |
| `PG16_IMAGE` | 否 | 覆盖 postgresql 镜像 |
| `MYSQLDATA` / `MYSQLPORT` / `MYSQLPASWD` | 否 | 仅在启用 mysql 组件时需要 |

`LOGROOT` 不存在时 php-fpm 起不来——docker 会把不存在的宿主路径建成 root 属主的空目录，
容器内 `www-data` 写不进去。先 `mkdir -p`。

## PHP 配置：改模板

```
etc/php/php.ini.base              +  etc/php/php.ini.dev | .prod
etc/php/php-fpm.d/www.conf.base   +  etc/php/php-fpm.d/www.conf.dev | .prod
```

`init.sh` 按顺序拼接，**后者覆盖前者的同名指令**。要改就改模板，然后重跑 `./init.sh`。
直接改生成物会在下次 `init.sh` 时丢失（首次生成前会备份成 `*.bak`）。

dev / prod 主要差异：

| 项 | dev | prod |
|---|---|---|
| `display_errors` | On | Off |
| `error_log` | `/dev/stderr` | `/var/log/php/php_errors.log` |
| `memory_limit` | -1 | 1026M（www.conf 里 `php_admin_value` 优先） |
| `max_execution_time` | 7200 | 1200（`request_terminate_timeout=1300s` 兜底） |
| opcache | 每次请求校验时间戳 | `validate_timestamps=0`，发代码后重载 php-fpm |
| `clear_env` | no | yes |
| PG / redis 端口 | 对外暴露 | 不暴露 |
| `slowlog` 阈值 | 5s | 10s |

重载 php-fpm：`docker exec php8-fpm kill -USR2 1`。

## nginx

- 主配置 `etc/nginx/nginx.conf`，含默认站点（`server_name _`，root `/www`）。
- 站点配置放 `etc/nginx/conf.d/*.conf`，纳入版本管理，`init.sh` 不触碰。
- **不要再定义第二个 `server_name _`**，否则告警 `conflicting server name "_"`。
- 站点里一律写 `fastcgi_pass php-fpm:9000;`：`php-fpm` 是主 PHP 服务的网络别名，
  切换 PHP 版本不用改任何站点配置。
- `client_max_body_size 164M`，与 php 的 `post_max_size` / `upload_max_filesize`（1024M）配套。

自定义站点骨架：

```nginx
server {
    listen 80;
    server_name example.test;
    root /www/example/web;
    index index.php index.html;

    location / {
        try_files $uri $uri/ /index.php$is_args$args;
    }

    location ~ \.php$ {
        fastcgi_pass php-fpm:9000;
        include fastcgi_params;
    }
}
```

## php-fpm

`etc/php/php-fpm.d/www.conf.base` 里已经定了 `listen = 0.0.0.0:9000`。

**但官方镜像自带的 `zz-docker.conf` 排序晚于 `www.conf`，会覆盖 `listen`**。
两条约束合起来：nginx 与 php-fpm 是不同容器，必须监听 `0.0.0.0`（不能是 `127.0.0.1`，
也不能是 unix socket），否则 502。

## postgresql

默认镜像 `docker.cnb.cool/doc5/lnmp:postgres16`，镜像内已 COPY
`/etc/postgresql/postgresql.conf` 并由 CMD 的 `-c config_file=...` 启用。

在 compose 里，`command:` 会整体取代镜像 CMD，所以参数覆盖要写在 compose 的 `command:` 里：

```yaml
command:
  - postgres
  - -c
  - listen_addresses=*
  - -c
  - max_connections=100
```

**不要把配置文件挂到 `/etc/postgresql/postgresql.conf`**：官方镜像是源码构建
（`/usr/local/pgsql`），不读 Debian 打包路径；这个挂载只会盖掉镜像里的文件。

连库：`docker exec -it postgresql psql -U postgres`。密码由 `POSTGRES_PASSWORD` 设定，
仅首次 initdb 生效。

## redis

`redis:7-alpine`，无持久化配置。dev 暴露 6379，prod 不暴露。需要持久化自己加
`volumes:` 与 `command: redis-server --appendonly yes`。

## mysql（可选）

默认关闭。要启用：`./init.sh` 里对 mysql 选 `y`，并在 `.env` 里补 `MYSQLDATA` / `MYSQLPORT` /
`MYSQLPASWD`。PHP 侧 `pdo_mysql` 一直保留在镜像里，切回 MySQL 不用换镜像。

## 常见故障

| 症状 | 排查 |
|---|---|
| 502 Bad Gateway | `docker compose logs php8-fpm`；多半是 `listen` 被 `zz-docker.conf` 改成 127.0.0.1 或 `LOGROOT` 不可写 |
| php-fpm 反复重启 | `LOGROOT` 目录不存在或权限不对 |
| 上传大文件失败 | nginx `client_max_body_size` 与 php `post_max_size` / `upload_max_filesize` 要对得上 |
| 改了 PHP 配置没生效 | 改的是生成物而不是模板，或没重跑 `./init.sh` / 没重载 php-fpm |
| prod 下改了代码没变化 | `opcache.validate_timestamps=0`，`docker exec php8-fpm kill -USR2 1` |
| nginx 告警 conflicting server name | 自己加的 conf 里用了 `server_name _`，删掉 |
| PG 起不来 / 参数没生效 | 看 compose 的 `command:` 是否覆盖了想改的项；配置文件挂载是无效的 |
