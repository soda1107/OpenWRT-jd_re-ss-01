#
# Copyright (C) 2015-2016 OpenWrt.org
#
# This is free software, licensed under the GNU General Public License v3.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=v2ray-geodata
PKG_RELEASE:=1

# 取 Loyalsoldier 最新 release；取不到用固定值。复现构建需同时传 GEODATA_TAG 与 GEODATA_SHA
GEODATA_PINNED_TAG:=202612072204
GEODATA_PINNED_SHA:=400210e8ce4a8edbe0597a9c0984d852f3922e9824d0d787366255c9bd030e51
GEODATA_CACHE:=$(TOPDIR)/tmp/.v2ray-geodata

# 一次构建只解析一次（缓存需两个字段且格式合法），避免 download/compile 两次解析不一致
GEODATA_RESOLVED:=$(shell awk 'NF==2 && $$1 ~ /^[0-9]{10,14}$$/ && $$2 ~ /^[0-9a-f]{64}$$/ {print; exit}' \
	$(GEODATA_CACHE) 2>/dev/null)

ifeq ($(origin GEODATA_TAG),command line)
  ifneq ($(origin GEODATA_SHA),command line)
    $(error GEODATA_TAG 与 GEODATA_SHA 必须同时从命令行指定)
  endif
  ifeq ($(shell printf '%s' '$(GEODATA_SHA)' | grep -Ec '^[0-9a-f]{64}$$'),0)
    $(error GEODATA_SHA 不是合法的 sha256（32 字节小写十六进制）)
  endif
else
  ifeq ($(origin GEODATA_SHA),command line)
    $(error GEODATA_SHA 不能单独指定，需同时给 GEODATA_TAG)
  endif
  ifeq ($(GEODATA_RESOLVED),)
    GEODATA_TAG:=$(shell curl -sIL -o /dev/null -w '%{url_effective}' --connect-timeout 5 --max-time 20 \
	https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest 2>/dev/null | sed 's|.*/tag/||')
    GEODATA_SHA:=$(if $(GEODATA_TAG),$(shell curl -fsSL --connect-timeout 5 --max-time 20 \
	https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/$(GEODATA_TAG)/rules.zip.sha256sum \
	2>/dev/null | awk 'NR==1 && $$1 ~ /^[0-9a-f]{64}$$/ {print $$1}'))
    ifeq ($(GEODATA_SHA),)
      $(warning geodata: 取不到最新版本或校验值，回退固定 $(GEODATA_PINNED_TAG))
      GEODATA_TAG:=$(GEODATA_PINNED_TAG)
      GEODATA_SHA:=$(GEODATA_PINNED_SHA)
    endif
    $(shell mkdir -p $(TOPDIR)/tmp && printf '%s %s\n' '$(GEODATA_TAG)' '$(GEODATA_SHA)' > $(GEODATA_CACHE).$$$$ && mv $(GEODATA_CACHE).$$$$ $(GEODATA_CACHE))
    $(info geodata: 新解析 $(GEODATA_TAG))
  else
    GEODATA_TAG:=$(word 1,$(GEODATA_RESOLVED))
    GEODATA_SHA:=$(word 2,$(GEODATA_RESOLVED))
    $(info geodata: 缓存命中 $(GEODATA_TAG))
  endif
endif

PKG_VERSION:=$(GEODATA_TAG)
PKG_SOURCE:=rules.zip
PKG_SOURCE_URL:=https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/$(GEODATA_TAG)/
PKG_HASH:=$(GEODATA_SHA)

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=sbwml <admin@cooluc.com>

include $(INCLUDE_DIR)/package.mk

define Package/v2ray-geodata/default
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  URL:=https://www.v2fly.org
  PKGARCH:=all
endef

define Package/v2ray-geoip
  $(call Package/v2ray-geodata/default)
  TITLE:=GeoIP List for V2Ray
  LICENSE:=CC-BY-SA-4.0
endef

define Package/v2ray-geosite
  $(call Package/v2ray-geodata/default)
  TITLE:=Geosite List for V2Ray
  LICENSE:=GPL-3.0
endef

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)
	unzip -o -j $(DL_DIR)/$(PKG_SOURCE) geoip.dat geosite.dat -d $(PKG_BUILD_DIR)
	test -s $(PKG_BUILD_DIR)/geoip.dat
	test -s $(PKG_BUILD_DIR)/geosite.dat
endef

define Build/Compile
endef

define Package/v2ray-geoip/install
	$(INSTALL_DIR) $(1)/usr/share/v2ray
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/geoip.dat $(1)/usr/share/v2ray/geoip.dat
endef

define Package/v2ray-geosite/install
	$(INSTALL_DIR) $(1)/usr/share/v2ray
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/geosite.dat $(1)/usr/share/v2ray/geosite.dat
endef

$(eval $(call BuildPackage,v2ray-geoip))
$(eval $(call BuildPackage,v2ray-geosite))
