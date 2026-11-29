# Деплой на VPS

Образы собираются **не на сервере**: на локальной машине (`build-images.sh`) или в GitHub Actions.
Сервер только скачивает готовые образы и запускает их через `docker compose`.

```
интернет ─► Caddy :80/:443 (HTTPS) ─► frontend (nginx: статика Angular)
                                          └─ /api/** ─► api-gateway ─► сервисы (Eureka, config-server)
                                                                           └─ Postgres, RabbitMQ
```

## Файлы

| Файл | Где лежит | Что делает |
|---|---|---|
| `Dockerfile` | корень бэкенда | один на все 9 модулей, модуль задаётся `--build-arg MODULE=...` |
| `.github/workflows/docker-images.yml` | бэкенд | при пуше в `main` собирает 9 образов в `ghcr.io` |
| `Dockerfile`, `nginx.conf` | фронтенд | сборка Angular, затем nginx |
| `.github/workflows/docker-image.yml` | фронтенд | при пуше в `master` собирает `events-frontend` |
| `deploy/docker-compose.yml` | бэкенд | весь стек для сервера |
| `deploy/.env.example` | бэкенд | шаблон настроек; на сервере копируется в `deploy/.env` |
| `deploy/build-images.sh` | бэкенд | локальная сборка и отправка образов |

## Сборка образов: вариант А, GitHub Actions

1. Закоммитить и запушить оба репозитория. Workflow соберёт образы
   `ghcr.io/<логин>/events-*:latest`; результат виден во вкладке **Actions**.
2. Пакеты в ghcr.io по умолчанию приватные. Тут два пути:
   - сделать их публичными: GitHub → профиль → **Packages** → пакет → *Package settings* → *Change visibility*;
   - или оставить приватными и залогиниться на сервере токеном с правом `read:packages`
     (GitHub → Settings → Developer settings → Personal access tokens):
     `echo <токен> | docker login ghcr.io -u <логин> --password-stdin`.

## Сборка образов: вариант Б, локально

```bash
deploy/build-images.sh push               # собрать и отправить в ghcr.io (сначала docker/podman login ghcr.io)
deploy/build-images.sh ssh root@<ip>      # без реестра: архив образов идёт прямо на сервер по ssh
```

Работает и с Docker, и с Podman. Maven выполняется один раз, остальные образы собираются из кэша
за секунды. Вариант с `ssh` при первом запуске передаёт около 1 ГБ, дальше передаются только изменения.

## Первый запуск на сервере

```bash
# 1. Docker
curl -fsSL https://get.docker.com | sh

# 2. Swap: без него 2 ГБ RAM не хватит (см. «Память» ниже)
fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
echo 'vm.swappiness=10' > /etc/sysctl.d/99-swap.conf && sysctl --system

# 3. Файрвол: наружу открыты только ssh и веб
ufw allow OpenSSH && ufw allow 80,443/tcp && ufw allow 443/udp && ufw enable

# 4. Код: нужны только папка deploy и конфиги
mkdir -p /opt/events && cd /opt/events
git clone https://github.com/Miloriarty/events-platform.git
git clone https://github.com/Miloriarty/events-config-repo.git

# 5. Настройки
cd events-platform/deploy
cp .env.example .env && nano .env        # пароли: openssl rand -base64 48

# 6. Запуск
docker compose pull                      # для варианта Б (ssh) этот шаг не нужен
docker compose up -d
docker compose ps                        # первый старт на 1 vCPU занимает несколько минут
```

Домен: A-запись `DOMAIN` должна указывать на IP сервера **до** запуска, иначе Caddy не получит
сертификат. Пока домена нет, ставьте `DOMAIN=:80` и `FRONTEND_URL=http://<ip>`.

## Обновление

```bash
# после нового пуша (вариант А) или build-images.sh (вариант Б)
cd /opt/events/events-platform/deploy
git pull                                 # если менялись compose, Caddyfile или .env.example
docker compose pull && docker compose up -d
docker image prune -f                    # удалить старые образы, место на диске ограничено
```

Изменили только настройки в `events-config-repo`: `git pull` в его клоне на сервере и перезапуск нужного
сервиса (`docker compose restart event-service`). Пересобирать образы не нужно.

Откат: `TAG=<короткий хэш> docker compose up -d`.

## Полезное

```bash
docker compose logs -f notification-service              # логи
docker stats --no-stream                                 # кто сколько ест памяти
ssh -L 8761:localhost:8761 -L 8080:localhost:8080 root@<ip>
#   затем на своём компьютере: http://localhost:8761 (Eureka), http://localhost:8080/swagger-ui.html

# резервная копия баз
docker compose exec -T postgres pg_dumpall -U postgres | gzip > backup-$(date +%F).sql.gz
```

## Память

Каждый Spring-сервис даже с `-Xmx96m`/`-Xmx128m` занимает примерно 180–250 МБ (проверено:
discovery-server после старта ≈180 МБ). Девять сервисов вместе с Postgres и RabbitMQ требуют
около 2–2,3 ГБ, это больше, чем есть на тарифе с 2 ГБ. Поэтому нужен swap: неактивные части JVM
уходят на NVMe-диск, и стек работает, но первый запуск и первые запросы будут медленными.
Если начнутся тормоза или в `docker compose logs` появятся `OutOfMemoryError` / перезапуски,
перейдите на тариф с 4 ГБ: compose при этом менять не нужно.
