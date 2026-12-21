# SPDX-License-Identifier: MIT
# 把上游固定版本的预编译 APK 数据段交给 OpenWrt 重新打包/签名；a53 资产无架构后缀。

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-nikki-concord
PKG_VERSION:=0.1.0
PKG_RELEASE:=54
PKG_LICENSE:=GPL-3.0-or-later

PKG_SOURCE:=luci-app-nikki-concord-$(PKG_VERSION)-r$(PKG_RELEASE).apk
PKG_SOURCE_URL:=https://github.com/user-7392/nikki-concord/releases/download/v$(PKG_VERSION)-r$(PKG_RELEASE)/
PKG_HASH:=58937e96eed2a04405882ca4f0d0bf0db30eb0d30e20a77f008845f3949e09b4

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-nikki-concord
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=Nikki Concord - LuCI service with the Concord core
  URL:=https://github.com/user-7392/nikki-concord
  PKGARCH:=aarch64_cortex-a53
  DEPENDS:=+luci-base +rpcd-mod-ucode +ucode-mod-uci +ca-bundle +curl +yq \
	+busybox +ip-full +jsonfilter +firewall4 +nftables-json \
	+kmod-inet-diag +kmod-nft-socket +kmod-nft-tproxy +kmod-tun +kmod-dummy \
	+libstdcpp6 +libgcc1
endef

define Package/luci-app-nikki-concord/description
Nikki Concord - LuCI service with the Concord core.
endef

define Package/luci-app-nikki-concord/conffiles
/etc/config/nikkic
/etc/nikkic/mixin.yaml
/etc/nikkic/profiles/default.yaml
endef

# 上游 APK 是 control/data 两段连续 gzip；只抽 data，避免带入未签名的 control 脚本
define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)/root
	python3 $(CURDIR)/unpack-apk.py $(DL_DIR)/$(PKG_SOURCE) $(PKG_BUILD_DIR)/root
endef

define Build/Compile
endef

define Package/luci-app-nikki-concord/install
	$(INSTALL_DIR) $(1)
	cp -a $(PKG_BUILD_DIR)/root/. $(1)/
endef

$(eval $(call BuildPackage,luci-app-nikki-concord))
