# ASUS Merlin Network Management System

Система управления сетевыми функциями для роутеров ASUS Merlin firmware, включая:

- **WAN Failover** - автоматическое переключение между двумя WAN-интерфейсами при сбое
- **Domain VPN Routing** - маршрутизация трафика по доменам через выбранный интерфейс (WAN или VPN)

## Содержание

1. [Требования](#требования)
2. [Установка](#установка)
3. [Использование](#использование)
4. [Конфигурация](#конфигурация)
5. [Примеры](#примеры)

## Требования

- ASUS Merlin firmware (версии 386.10+, 388.x, 102.x)
- JFFS custom scripts включены
- Установленные пакеты: `iproute2`, `iptables`, `dig` или `nslookup`

### Установка дополнительных пакетов

Через Entware:

```bash
opkg update
opkg install ip-full iptables ip6tables coreutils-dig bind-utils
```

## Установка

### Автоматическая установка

```bash
# Подключитесь по SSH к роутеру и выполните:
sh /jffs/scripts/install.sh install
```

### Ручная установка

```bash
# Скопируйте скрипты в /jffs/scripts/
scp scripts/*.sh admin@router:/jffs/scripts/

# На роутере:
chmod +x /jffs/scripts/*.sh
```

## Использование

### WAN Failover

После установки доступна команда `wan-failover`:

```bash
wan-failover menu      # Открыть интерактивное меню
wan-failover status    # Показать статус
wan-failover run       # Запустить мониторинг (один раз)
wan-failover manual    # Ручной режим мониторинга
```

### Domain VPN Routing

После установки доступна команда `domain-vpn`:

```bash
domain-vpn menu        # Открыть интерактивное меню
domain-vpn status      # Показать статус
domain-vpn querypolicy <name>  # Обновить IP-адреса политики
```

## Конфигурация

### WAN Failover

Файл конфигурации: `/jffs/configs/wan-failover.conf`

```bash
# Параметры мониторинга
WAN0TARGET=8.8.8.8         # Цель пинга для WAN0 (по умолчанию Google DNS)
WAN1TARGET=8.8.4.4         # Цель пинга для WAN1
PINGCOUNT=3                # Количество пингов
PINGTIMEOUT=1              # Таймаут пинга в секундах

# Режимы работы
RUNMODE=failover           # failover или lb (load balancing)

# QoS настройки (опционально)
WAN0_QOS_ENABLE=0          # Включить QoS для WAN0
WAN0_QOS_IBW=102400        # Входящая скорость (Kbps)
WAN0_QOS_OBW=102400        # Исходящая скорость (Kbps)

# Email уведомления
SENDEMAIL=1                # Отправлять email при смене WAN
```

### Domain VPN Routing

Файлы конфигурации:

- `/jffs/configs/domain_vpn_routing/global.conf` - глобальные настройки
- `/jffs/configs/domain_vpn_routing/domain_vpn_routing.conf` - политики маршрутизации

#### Формат политики:

```
POLICY_NAME|ENABLED|DOMAINS|INTERFACE|VERBOSELOGGING|PRIVATEIPS|ADDCNAMES
```

Пример:
```
Netflix|1||wgc1|1|0|0
```

## Примеры

### Пример 1: Маршрутизация Netflix через WireGuard VPN

1. Создайте политику:
```bash
domain-vpn menu
# Выберите "Create Policy"
# Введите имя: netflix
# Добавьте домены: netflix.com, nflximg.net, nflxvideo.net
# Выберите интерфейс: wgc1 (ваш WireGuard клиент)
```

2. Запустите обновление IP-адресов:
```bash
domain-vpn querypolicy netflix
```

### Пример 2: Основной WAN с резервным

Конфигурация по умолчанию уже настроена для failover режима.

Проверьте статус:
```bash
wan-failover status
```

### Пример 3: Балансировка нагрузки

Измените конфигурацию в `/jffs/configs/wan-failover.conf`:

```bash
RUNMODE=lb
```

### Пример 4: ASN-based маршрутизация

Создайте политику для всего диапазона IP конкретного автономного системного номера:

```bash
domain-vpn menu
# Выберите "Create ASN Policy"
# Введите номер ASN (например, 15169 для Google)
```

## Структура проекта

```
asusmerlin/
├── scripts/
│   ├── common.sh              # Общие функции
│   ├── wan-failover.sh        # Основной скрипт failover
│   ├── domain_vpn_routing.sh  # Скрипт domain-based routing
│   └── install.sh             # Скрипт установки
├── docs/
│   └── README.md              # Документация (этот файл)
└── examples/
    ├── wan-failover.conf      # Пример конфигурации failover
    └── policies/              # Примеры политик domain routing
```

## Удаление

```bash
sh /jffs/scripts/install.sh uninstall
```

Конфигурационные файлы будут сохранены.

## Поддержка

Для вопросов и проблем создайте issue в репозитории проекта.
