include $(TOPDIR)/rules.mk

PKG_NAME:=ecnt-igmp-cmd
PKG_VERSION:=1.0
PKG_RELEASE:=1

include $(INCLUDE_DIR)/package.mk

define Package/ecnt-igmp-cmd
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Airoha multicast ioctl test tool (/dev/ecnt_igmp)
  DEPENDS:=@TARGET_airoha
endef

define Package/ecnt-igmp-cmd/description
  Userspace tool to program multicast entries into the Airoha PPE FOE
  table via /dev/ecnt_igmp. Used by mcast-verify for hardware validation.
endef

# Compile straight from the local ./src dir (no PKG_SOURCE download).
define Build/Compile
	mkdir -p $(PKG_BUILD_DIR)
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall \
		-o $(PKG_BUILD_DIR)/ecnt_igmp_cmd $(CURDIR)/src/ecnt_igmp_cmd.c
endef

define Package/ecnt-igmp-cmd/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/ecnt_igmp_cmd $(1)/usr/sbin/ecnt_igmp_cmd
endef

$(eval $(call BuildPackage,ecnt-igmp-cmd))
