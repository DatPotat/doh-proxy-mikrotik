# DNS-прокси для MikroTik

Клиенты используют DNS роутера. RouterOS передаёт запросы контейнеру по TCP/UDP 53. Внутри сети этот участок не шифруется. Контейнер кэширует ответы и выбирает одного из двух быстрых операторов среди Google, Cloudflare, Quad9, NextDNS и Cisco OpenDNS Public.

Для каждого оператора dnscrypt-proxy сначала пробует HTTP/3 по UDP 443, при недоступности использует HTTP/2 по TCP 443. Оставьте оба транспорта открытыми. Повторная попытка HTTP/3 может задержаться на 30 минут или до перезапуска. IP операторов заданы в [конфигурации](dnscrypt-proxy.toml). При полной потере DoH и включённых фильтрах новые внешние имена не разрешаются.

## 1. Выбрать платформу и собрать образ

Нужны RouterOS 7.23 или новее с пакетом `container` той же версии, что и система, и правильное время для TLS. В терминале RouterOS выполните следующие команды.

```routeros
/system/resource/print
/system/package/print
/system/device-mode/print
```

Выберите платформу по полям `architecture-name` и `cpu` роутера. Архитектура компьютера для сборки может отличаться.

| RouterOS и процессор | Docker Buildx `--platform` |
|---|---|
| `arm` с ARMv7 | `linux/arm/v7` |
| `arm64` | `linux/arm64` |
| `x86_64` или 64-битная x86-система, включая CHR на x86-64 | `linux/amd64` |
| `x86` с 32-битной средой контейнеров (i686) | `linux/386` |

Для x86 уточните разрядность среды RouterOS перед выбором образа.

**Исключение для ARM.** Устройства с EN7562CT требуют ARMv5. Текущий образ Alpine для них не подходит. Для MIPSBE, MMIPS, SMIPS, TILE и PowerPC пакет [Container](https://help.mikrotik.com/docs/spaces/ROS/pages/84901929/Container) недоступен.

Если режим контейнеров отключён, выполните `/system/device-mode/update container=yes` и следуйте подсказке RouterOS. На физических устройствах потребуется подтверждение у роутера.

На компьютере с Docker Buildx замените `PLATFORM` значением из таблицы и выполните команду в каталоге проекта. Для каждого устройства нужен архив с одной подходящей платформой.

```sh
docker buildx build --platform PLATFORM --no-cache --provenance=false --sbom=false --output type=oci,dest=dns-doh-local.tar .
```

## 2. Выделить каталог на накопителе

На одном разделе USB-диска ext4 создайте отдельный каталог для каждого контейнера. Для DNS-прокси используйте `doh/`. Другие контейнеры размещайте рядом, каждый со своим каталогом конфигурации и `root-dir`. Переразбивать диск не нужно.

Проверьте путь через `/file/print` и замените `usb1-part1` на имя своего раздела. Подойдёт и другой постоянный диск, включая виртуальный диск CHR. Создайте только отсутствующие каталоги.

```routeros
/file/add name=usb1-part1/doh type=directory
/file/add name=usb1-part1/doh/config type=directory
/file/add name=usb1-part1/doh/tmp type=directory
/container/config/print
```

Через Files в WinBox загрузите архив и конфигурацию по указанным путям.

- `usb1-part1/doh/dns-doh-local.tar`
- `usb1-part1/doh/config/dnscrypt-proxy.toml`

**Параметр `tmpdir` общий для всех контейнеров RouterOS.** Если он уже указывает на внешний диск, оставьте его без изменений. Чтобы использовать `doh/tmp` только на время импорта, запишите прежнее значение, дождитесь завершения других импортов и выполните команду ниже.

```routeros
/container/config/set tmpdir=usb1-part1/doh/tmp
```

## 3. Создать сеть и запустить

Пример для свободной подсети `10.255.53.0/30`. При обновлении сохраните старый образ и TOML. Используйте отдельные имена и новый root-dir, не перезаписывайте работающий контейнер.

```routeros
/interface/bridge/add name=doh-bridge
/ip/address/add address=10.255.53.1/30 interface=doh-bridge
/interface/veth/add name=veth-doh address=10.255.53.2/30 gateway=10.255.53.1
/interface/bridge/port/add bridge=doh-bridge interface=veth-doh
```

**До запуска** настройте изоляцию контейнера и NAT. Монтируйте в контейнер только `doh/config`. Каталог `doh/root` для файловой системы контейнера создаст RouterOS.

```routeros
/container/mounts/add list=doh-config src=usb1-part1/doh/config dst=/config
/container/add name=dns-doh file=usb1-part1/doh/dns-doh-local.tar interface=veth-doh root-dir=usb1-part1/doh/root mountlists=doh-config logging=yes start-on-boot=no
/container/print
```

Дождитесь `stopped`. Если временно меняли `tmpdir`, верните прежнее значение до импорта других контейнеров. Запустите DNS-прокси и проверьте лог.

```routeros
/container/start [find where name="dns-doh"]
/log/print where topics~"container"
```

При доступности всех операторов появится `live servers: 5`. До переключения проверьте прямой запрос:

```routeros
:put [:resolve domain-name=example.com server=10.255.53.2]
```

## 4. Переключить сеть

1. Сохраните исходные настройки. Разрешите доступ к DNS роутера по TCP и UDP на порту 53 только из доверенных сетей.
2. Проверьте `/ip/dns/print`, VPN и локальные зоны. Отключите получение посторонних DNS на WAN, включая DHCP, PPPoE и IPv6. Команда ниже заменяет текущий DNS и отключает встроенный DoH.
3. Выполните в терминале:

```routeros
/ip/dns/set servers=10.255.53.2 use-doh-server="" allow-remote-requests=yes
/ip/dns/cache/flush
:put [:resolve example.org]
```

Выдайте клиентам LAN-адрес роутера через DHCP и IPv6 RA/RDNSS, обновите аренды. Проверьте с клиента разрешение имён через роутер.

**Необязательно.** Если все клиенты должны использовать DNS роутера, заблокируйте в цепочке `forward` прямые запросы клиентов к внешним DNS по TCP и UDP на порт 53. Если рабочий VPN использует собственные DNS-серверы, пропустите этот шаг или добавьте для них исключения.

Включите автозапуск и перезапуск при сбое с лимитом в 5 попыток за минуту.

```routeros
/container/set [find where name="dns-doh"] start-on-boot=yes restart-policy=on-failure restart-max-count=5 restart-interval=1m
```

Проверьте запуск после перезагрузки с подключённым диском. Для изменения TOML остановите контейнер командой `/container/stop [find where name="dns-doh"]`, замените файл на диске и запустите снова. При смене IP операторов обновите список `doh-upstream`.

[Документация MikroTik](https://help.mikrotik.com/docs/spaces/ROS/pages/84901929/Container)
