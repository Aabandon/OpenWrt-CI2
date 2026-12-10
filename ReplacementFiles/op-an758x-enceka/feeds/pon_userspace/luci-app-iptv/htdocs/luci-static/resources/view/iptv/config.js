// SPDX-License-Identifier: Apache-2.0

'use strict';
'require form';
'require network';
'require uci';
'require view';

function validateIfname(sectionId, value) {
	if (!/^[A-Za-z0-9_.:-]{1,15}$/.test(value || ''))
		return _('Use a Linux network device name containing at most 15 characters.');

	return true;
}

return view.extend({
	load: function() {
		return network.getDevices();
	},

	render: function(devices) {
		var m, s, o, currentPort, lanPorts;

		m = new form.Map('iptv', _('IPTV'),
			_('Configure operator service and multicast VLANs. Manual configuration mode is active: this device uses hand-written network, firewall and omcproxy files. Saving this page runs iptv-apply, which rebuilds and reloads all three.'));

		s = m.section(form.NamedSection, 'config', 'iptv');
		s.anonymous = true;
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', _('Enable'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.ListValue, 'mode', _('Access topology'),
			_('Select how IPTV reaches the set-top box or LAN clients.'));
		o.default = 'wan_only';
		o.rmempty = false;
		o.value('wan_only', _('Upstream only (keeps all LAN ports in br-lan)'));
		o.value('route', _('Routed set-top box port'));
		o.value('bridge', _('Layer 2 transparent bridge'));
		o.depends('enabled', '1');

		currentPort = uci.get('iptv', 'config', 'lan_port');
		lanPorts = devices.map(function(device) {
			return device.getName();
		}).filter(function(name) {
			return /^lan[0-9]+$/.test(name);
		}).sort();

		o = s.option(form.ListValue, 'lan_port', _('IPTV LAN port'),
			_('Optional. Required only for routed or transparent bridge topology. The selected port is moved out of br-lan.'));
		o.rmempty = true;
		o.value('', _('Do not bind a LAN port'));
		lanPorts.forEach(function(name) {
			o.value(name);
		});
		if (currentPort && lanPorts.indexOf(currentPort) < 0)
			o.value(currentPort);
		o.depends('enabled', '1');
		o.depends('mode', /^(route|bridge)$/);

		o = s.option(form.Value, 'uplink', _('Uplink device'),
			_('Network device carrying the operator VLANs, normally pon0.'));
		o.default = 'pon0';
		o.rmempty = false;
		o.validate = validateIfname;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'service_vlan', _('Service VLAN'),
			_('Carries DHCP, authentication, video on demand and, when no separate multicast VLAN is set, multicast traffic.'));
		o.placeholder = '43';
		o.datatype = 'range(1,4094)';
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'multicast_vlan', _('Multicast VLAN'),
			_('Optional. In separate multicast VLAN mode, IPv4 multicast flows downstream and IGMP is allowed upstream.'));
		o.placeholder = '40';
		o.datatype = 'range(1,4094)';
		o.rmempty = true;
		o.depends('enabled', '1');
		o.validate = function(sectionId, value) {
			var serviceVlan = this.section.formvalue(sectionId, 'service_vlan');

			if (value && value === serviceVlan)
				return _('Leave the multicast VLAN empty when both services use the same VLAN.');

			return true;
		};

		o = s.option(form.Value, 'igmp_vlan', _('IGMP upstream VLAN'),
			_('Optional. Leave empty to use the multicast VLAN, or the service VLAN when no separate multicast VLAN is configured.'));
		o.placeholder = _('Same as multicast traffic');
		o.datatype = 'range(1,4094)';
		o.rmempty = true;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'query_interval',
			_('IGMP query interval (seconds)'),
			_('Downstream general query interval. The stock 125s with robustness 2 gives a ~260s membership lifetime, which can freeze IPTV after ~260s. 60s keeps membership alive.'));
		o.datatype = 'range(10,600)';
		o.default = '60';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'robustness',
			_('IGMP robustness'),
			_('Robustness variable. Membership lifetime is roughly query_interval * robustness.'));
		o.datatype = 'range(1,7)';
		o.default = '2';
		o.depends('enabled', '1');

		o = s.option(form.Flag, 'fast_leave',
			_('Fast leave'),
			_('Drop a group immediately on leave instead of waiting for the membership timeout.'));
		o.default = '1';
		o.depends('enabled', '1');

		o = s.option(form.DynamicList, 'altnet',
			_('Allowed multicast source networks'),
			_('Only relay multicast from these source networks (CIDR, e.g. 100.64.0.0/10). This is the omcproxy equivalent of igmpproxy altnet. If empty, all sources are accepted.'));
		o.datatype = 'cidr';
		o.placeholder = '100.64.0.0/10';
		o.depends('enabled', '1');
		o.validate = function(section_id, value) {
			var first;

			if (!value)
				return true;
			first = parseInt(String(value).split('.')[0], 10);
			if (first >= 224 && first <= 239)
				return _('This is a multicast group (destination) address, not a source network. Enter a unicast source network such as 10.0.0.0/8, or leave the list empty to accept all sources.');
			return true;
		};

		o = s.option(form.ListValue, 'igmp_version',
			_('Upstream IGMP version'),
			_('Force the IGMP version on the upstream interface. 0 = kernel default (v3). Use v2 if the operator requires it.'));
		o.value('0', _('Auto (default)'));
		o.value('2', _('IGMPv2'));
		o.value('3', _('IGMPv3'));
		o.default = '0';
		o.depends('enabled', '1');

		o = s.option(form.Flag, 'dhcp_client',
			_('IPTV DHCP client'),
			_('Obtain an IPTV-internal address on the service VLAN. Some operators require this (with the STB MAC) before delivering multicast or allowing RTSP unicast access.'));
		o.default = '0';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'dhcp_mac',
			_('STB MAC for DHCP'),
			_('Clone this MAC (the set-top box MAC) onto the service VLAN sub-interface and use it as DHCP client ID.'));
		o.placeholder = 'AA:BB:CC:DD:EE:FF';
		o.datatype = 'macaddr';
		o.depends('enabled', '1');
		o.depends('dhcp_client', '1');

		o = s.option(form.Flag, 'dhcp_default_route',
			_('Install default route from IPTV DHCP'),
			_('Off by default to keep IPTV routes isolated from the main WAN. Enable only if the gateway must route IPTV traffic.'));
		o.default = '0';
		o.depends('enabled', '1');
		o.depends('dhcp_client', '1');

		o = s.option(form.Flag, 'dhcp_use_dns',
			_('Use DNS from IPTV DHCP'),
			_('Off by default to avoid overriding the main WAN DNS.'));
		o.default = '0';
		o.depends('enabled', '1');
		o.depends('dhcp_client', '1');

		var origSave = m.save.bind(m);

		m.save = function(cb, silent) {
			var msg = _('Saving the IPTV page runs iptv-apply: it rebuilds network, firewall and omcproxy and reloads them. Hand-written configuration will be overwritten. Continue?');

			if (!window.confirm(msg))
				return Promise.resolve();
			return origSave(cb, silent);
		};

		return m.render();
	}
});
