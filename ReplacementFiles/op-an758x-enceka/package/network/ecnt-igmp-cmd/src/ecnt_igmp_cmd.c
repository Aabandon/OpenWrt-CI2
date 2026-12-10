/* Minimal userspace tool for /dev/ecnt_igmp compatibility layer.
 * Command-line syntax mirrors the stock FiberHome ecnt_igmp_cmd.
 *
 * Build (cross toolchain):
 *   aarch64-openwrt-linux-gcc -O2 -o ecnt_igmp_cmd ecnt_igmp_cmd.c
 *
 * Usage:
 *   ecnt_igmp_cmd set_snooping 1
 *   ecnt_igmp_cmd set_mode 5
 *   ecnt_igmp_cmd set_entry_add ipv4 239.1.1.1 01:00:5e:01:01:01 \
 *       0x1f 0 5 0x8100 0x0064 0x8100 0x0065
 *   ecnt_igmp_cmd set_entry_del ipv4 239.1.1.1 01:00:5e:01:01:01 \
 *       0x1f 0 5 0x8100 0x0064 0x8100 0x0065
 *   ecnt_igmp_cmd get_mode
 *   ecnt_igmp_cmd get_snooping
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <arpa/inet.h>

#define DEV "/dev/ecnt_igmp"

#define ECNT_IGMP_ENTRY_ADD		1
#define ECNT_IGMP_ENTRY_DEL		2
#define ECNT_IGMP_ENTRY_UPDATE		3
#define ECNT_IGMP_MODE_SET		7
#define ECNT_IGMP_MODE_GET		8
#define ECNT_IGMP_SNOOP_SET		9
#define ECNT_IGMP_SNOOP_GET		10

struct ecnt_igmp_entry {
	uint8_t  is_ipv4;
	uint8_t  _res0;
	uint16_t port_mask;
	uint8_t  _res1[12];
	uint8_t  ip[16];
	uint8_t  filter_mode;
	uint8_t  _res2[0x16];
	uint8_t  mac[6];
	uint8_t  _res3[3];
	uint32_t vlan_mode;
	uint16_t outer_tpid;
	uint16_t outer_tci;
	uint16_t inner_tpid;
	uint16_t inner_tci;
	uint8_t  _res4[4];
} __attribute__((packed));

static int parse_mac(const char *s, uint8_t out[6])
{
	return sscanf(s, "%2hhx:%2hhx:%2hhx:%2hhx:%2hhx:%2hhx",
		      &out[0], &out[1], &out[2], &out[3], &out[4], &out[5]) == 6 ? 0 : -1;
}

static int fill_entry(struct ecnt_igmp_entry *e, int argc, char **argv)
{
	/* argv[0]=ipv4|ipv6 argv[1]=ip argv[2]=mac argv[3]=portmask
	 * argv[4]=vlanid argv[5]=filter_mode argv[6]=outer_tpid
	 * argv[7]=outer_tci argv[8]=inner_tpid argv[9]=inner_tci */
	memset(e, 0, sizeof(*e));
	if (argc < 10)
		return -1;

	e->is_ipv4 = (strcmp(argv[0], "ipv4") == 0);
	if (e->is_ipv4) {
		struct in_addr a;
		if (inet_pton(AF_INET, argv[1], &a) != 1)
			return -1;
		memcpy(e->ip, &a, 4);
	} else {
		struct in6_addr a6;
		if (inet_pton(AF_INET6, argv[1], &a6) != 1)
			return -1;
		memcpy(e->ip, &a6, 16);
	}
	if (parse_mac(argv[2], e->mac))
		return -1;

	e->port_mask  = (uint16_t)strtoul(argv[3], NULL, 0);
	e->vlan_mode  = strtoul(argv[4], NULL, 0);
	e->filter_mode= (uint8_t)strtoul(argv[5], NULL, 0);
	e->outer_tpid = (uint16_t)strtoul(argv[6], NULL, 0);
	e->outer_tci  = (uint16_t)strtoul(argv[7], NULL, 0);
	e->inner_tpid = (uint16_t)strtoul(argv[8], NULL, 0);
	e->inner_tci  = (uint16_t)strtoul(argv[9], NULL, 0);
	return 0;
}

int main(int argc, char **argv)
{
	struct ecnt_igmp_entry e;
	uint32_t mode;
	uint8_t snoop;
	unsigned int cmd = 0;
	int fd, ret;

	if (argc < 2) {
		fprintf(stderr, "usage: %s <subcmd> [args...]\n", argv[0]);
		return 1;
	}

	fd = open(DEV, O_RDWR);
	if (fd < 0) {
		perror("open " DEV);
		return 1;
	}

	if (!strcmp(argv[1], "set_entry_add") ||
	    !strcmp(argv[1], "set_entry_update") ||
	    !strcmp(argv[1], "set_entry_del")) {
		if (fill_entry(&e, argc - 2, argv + 2)) {
			fprintf(stderr, "bad entry args\n");
			close(fd);
			return 1;
		}
		cmd = !strcmp(argv[1], "set_entry_add") ? ECNT_IGMP_ENTRY_ADD :
		      !strcmp(argv[1], "set_entry_update") ? ECNT_IGMP_ENTRY_UPDATE :
		      ECNT_IGMP_ENTRY_DEL;
		ret = ioctl(fd, cmd, &e);
	} else if (!strcmp(argv[1], "set_mode")) {
		mode = strtoul(argv[2], NULL, 0);
		ret = ioctl(fd, ECNT_IGMP_MODE_SET, &mode);
	} else if (!strcmp(argv[1], "get_mode")) {
		ret = ioctl(fd, ECNT_IGMP_MODE_GET, &mode);
		if (!ret) printf("filter mode = %u\n", mode);
	} else if (!strcmp(argv[1], "set_snooping")) {
		snoop = strtoul(argv[2], NULL, 0);
		ret = ioctl(fd, ECNT_IGMP_SNOOP_SET, &snoop);
	} else if (!strcmp(argv[1], "get_snooping")) {
		ret = ioctl(fd, ECNT_IGMP_SNOOP_GET, &snoop);
		if (!ret) printf("snooping = %u\n", snoop);
	} else {
		fprintf(stderr, "unknown subcmd: %s\n", argv[1]);
		close(fd);
		return 1;
	}

	close(fd);
	if (ret < 0) {
		perror("ioctl");
		return 1;
	}
	printf("success.\n");
	return 0;
}
