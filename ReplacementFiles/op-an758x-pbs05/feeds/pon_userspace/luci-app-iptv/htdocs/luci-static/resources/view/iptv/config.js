// SPDX-License-Identifier: Apache-2.0

'use strict';
'require dom';
'require form';
'require fs';
'require network';
'require uci';
'require ui';
'require view';

function validateIfname(sectionId, value) {
	if (!/^[A-Za-z0-9_.:-]{1,15}$/.test(value || ''))
		return _('Use a Linux network device name containing at most 15 characters.');

	return true;
}

return view.extend({
	load: function() {
		// Migrate the legacy "route" mode to "bridge" with a bound LAN port:
		// the two are now a single bridge topology with an optional port.
		var mode = uci.get('iptv', 'config', 'mode');
		if (mode === 'route')
			uci.set('iptv', 'config', 'mode', 'bridge');
		return network.getDevices();
	},

	render: function(devices) {
		var m, s, o, currentPort, lanPorts;

		// LuCI depends entries are OR'ed; a single object is AND'ed. These two
		// rules mean: show when (enabled & standalone) OR (enabled & bridge with
		// no LAN port bound). A bound bridge port hides the L3-only fields.
		var showL3 = [
			{ enabled: '1', mode: 'wan_only' },
			{ enabled: '1', mode: 'bridge', lan_port: 'none' }
		];

		m = new form.Map('iptv', _('IPTV'),
			_('Configure operator service and multicast VLANs. Saving applies the values to the iptv_svc and iptv_mc interfaces, generates policy routing rules and the multicast firewall rule from the Allowed multicast networks, and points omcproxy at them. WAN and LAN are left untouched.'));

		s = m.section(form.NamedSection, 'config', 'iptv');
		s.anonymous = true;
		s.tab('basic', _('Basic'));
		s.tab('multicast', _('Multicast'));
		s.tab('routing', _('Routing & DHCP'));
		s.addremove = false;

		o = s.taboption('basic', form.Flag, 'enabled', _('Enable'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'mode', _('Access topology'),
			_('Choose how IPTV reaches the set-top box: a standalone VLAN, or a br-iptv bridge with an optional LAN port binding.'));
		o.default = 'wan_only';
		o.rmempty = false;
		o.value('wan_only', _('Standalone VLAN (no bridge, all LAN ports in br-lan)'));
		o.value('bridge', _('br-iptv bridge (optional LAN port binding)'));
		o.depends('enabled', '1');

		currentPort = uci.get('iptv', 'config', 'lan_port');
		if (currentPort === '')
			currentPort = 'none';
		lanPorts = devices.map(function(device) {
			return device.getName();
		}).filter(function(name) {
			return /^lan[0-9]+$/.test(name);
		}).sort();
		o = s.taboption('basic', form.ListValue, 'lan_port', _('IPTV LAN port'),
			_('Only used in the bridge topology. Leave unbound to keep all LAN ports in br-lan and deliver multicast to all of them via omcproxy; bind a port to move it out of br-lan and bridge it directly with the IPTV VLANs (set-top box dials on its own).'));
		o.rmempty = true;
		o.default = 'none';
		o.value('none', _('Do not bind a LAN port'));
		lanPorts.forEach(function(name) {
			o.value(name);
		});
		if (currentPort && lanPorts.indexOf(currentPort) < 0)
			o.value(currentPort);
		o.depends({ enabled: '1', mode: 'bridge' });
		o = s.taboption('basic', form.Value, 'uplink', _('Uplink device'),
			_('Network device carrying the operator VLANs, normally pon0.'));
		o.default = 'pon0';
		o.rmempty = false;
		o.validate = validateIfname;
		o.depends('enabled', '1');

		o = s.taboption('basic', form.Value, 'service_vlan', _('Service VLAN'),
			_('Carries DHCP, authentication, video on demand and, when no separate multicast VLAN is set, multicast traffic.'));
		o.placeholder = '43';
		o.datatype = 'range(1,4094)';
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.taboption('basic', form.Value, 'multicast_vlan', _('Multicast VLAN'),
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

		o = s.taboption('basic', form.Value, 'igmp_vlan', _('IGMP upstream VLAN'),
			_('Optional. A VLAN dedicated to IGMP Join/Leave when it differs from both the service and multicast VLANs. Leave empty to use the service or multicast VLAN. Not used when a LAN port is bound to the bridge (the set-top box dials on its own).'));
		o.placeholder = _('Same as multicast traffic');
		o.datatype = 'range(1,4094)';
		o.rmempty = true;
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.Flag, 'lan_igmp_snooping',
			_('Enable IGMP snooping on br-lan'),
			_('Keeps multicast off LAN ports with no subscribers (notably WiFi) instead of flooding all ports. Applies to the standalone-VLAN and unbound-bridge topologies, where omcproxy routes multicast into br-lan.'));
		o.default = '1';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.Value, 'query_interval',
			_('IGMP query interval (seconds)'),
			_('Downstream general query interval. The stock 125s with robustness 2 gives a ~260s membership lifetime, which can freeze IPTV after ~260s. 60s keeps membership alive.'));
		o.datatype = 'range(10,600)';
		o.default = '60';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.Value, 'robustness',
			_('IGMP robustness'),
			_('Robustness variable. Membership lifetime is roughly query_interval * robustness.'));
		o.datatype = 'range(1,7)';
		o.default = '2';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.Flag, 'fast_leave',
			_('Fast leave'),
			_('Drop a group immediately on leave instead of waiting for the membership timeout.'));
		o.default = '1';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.DynamicList, 'altnet',
			_('Allowed multicast networks'),
			_('CIDR networks used by the Allow-Multicast-UDP firewall rule and the policy routing rules. Enter the multicast groups you watch (e.g. 224.0.0.0/4 for all multicast, or a narrower range such as 226.0.1.0/24) and any unicast source networks (e.g. 10.0.0.0/8).'));
		o.datatype = 'cidr';
		o.placeholder = '224.0.0.0/4';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('multicast', form.ListValue, 'igmp_version',
			_('Upstream IGMP version'),
			_('Force the IGMP version on the upstream interface. 0 = kernel default (v3). Use v2 if the operator requires it.'));
		o.value('0', _('Auto (default)'));
		o.value('2', _('IGMPv2'));
		o.value('3', _('IGMPv3'));
		o.default = '0';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('routing', form.Value, 'route_table',
			_('Override IPv4 routing table'),
			_('Optional. Leave empty to not generate any policy routing rules or set ip4table. When set, each Allowed multicast network gets a rule that looks up this table and both IPTV interfaces use it (e.g. 168).'));
		o.placeholder = '168';
		o.datatype = 'range(1,65535)';
		o.rmempty = true;
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('routing', form.Value, 'svc_metric',
			_('Service interface metric'),
			_('Optional. Leave empty to not set a metric. When set, use a value higher than the main WAN metric (e.g. 50 vs WAN 1) so the internet default route wins.'));
		o.placeholder = '50';
		o.datatype = 'uinteger';
		o.rmempty = true;
		o.depends({ enabled: '1', mode: 'wan_only', dhcp_client: '1' });
		o.depends({ enabled: '1', mode: 'bridge', lan_port: 'none', dhcp_client: '1' });
		o = s.taboption('routing', form.Value, 'wan_metric',
			_('Main WAN interface metric'),
			_('Optional. Leave empty to leave WAN unchanged. When set, the WAN metric is changed to this value, which must stay lower than the service interface metric (e.g. 1 vs 50).'));
		o.placeholder = '1';
		o.datatype = 'uinteger';
		o.rmempty = true;
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('routing', form.Flag, 'dhcp_client',
			_('IPTV DHCP client'),
			_('Obtain an IPTV-internal address on the service VLAN. Some operators require this (with the STB MAC) before delivering multicast or allowing RTSP unicast access.'));
		o.default = '0';
		o.depends(showL3[0]);
		o.depends(showL3[1]);
		o = s.taboption('routing', form.Value, 'dhcp_mac',
			_('STB MAC for DHCP'),
			_('Clone this MAC (the set-top box MAC) onto the service VLAN sub-interface and use it as DHCP client ID.'));
		o.placeholder = 'AA:BB:CC:DD:EE:FF';
		o.datatype = 'macaddr';
		o.depends({ enabled: '1', mode: 'wan_only', dhcp_client: '1' });
		o.depends({ enabled: '1', mode: 'bridge', lan_port: 'none', dhcp_client: '1' });
		o = s.taboption('routing', form.Value, 'dhcp_hostname',
			_('Hostname sent in DHCP request'),
			_('Optional. Leave empty to send no hostname (the LuCI "do not send hostname" option). Enter a value to send that custom hostname instead.'));
		o.placeholder = _('Do not send hostname');
		o.rmempty = true;
		o.depends({ enabled: '1', mode: 'wan_only', dhcp_client: '1' });
		o.depends({ enabled: '1', mode: 'bridge', lan_port: 'none', dhcp_client: '1' });
		o = s.taboption('routing', form.Flag, 'dhcp_default_route',
			_('Install default route from IPTV DHCP'),
			_('Off by default to keep IPTV routes isolated from the main WAN. Enable only if the gateway must route IPTV traffic.'));
		o.default = '0';
		o.depends({ enabled: '1', mode: 'wan_only', dhcp_client: '1' });
		o.depends({ enabled: '1', mode: 'bridge', lan_port: 'none', dhcp_client: '1' });
		o = s.taboption('routing', form.Flag, 'dhcp_use_dns',
			_('Use DNS from IPTV DHCP'),
			_('Off by default to avoid overriding the main WAN DNS.'));
		o.default = '0';

		var origSave = m.save.bind(m);

		// Apply the config after UCI is committed by running the apply script.
		function applyIptv() {
			return fs.exec('/usr/libexec/iptv-apply', ['reload']).then(function(res) {
				if (res && res.code !== 0)
					ui.addNotification(null, E('p', {}, 'iptv-apply failed: ' + (res.stderr || res.stdout || res.code)));
			}).catch(function(e) {
				// Never let an apply error break LuCI's save/apply chain.
				ui.addNotification(null, E('p', {}, 'iptv-apply error: ' + (e && e.message ? e.message : e)));
			});
		}

		m.save = function(cb, silent) {
			// Keep the original msgid so the shipped .lmo translation applies
			// (a changed msgid shows untranslated English until a rebuild).
			var msg = _('Saving applies the VLANs to iptv_svc / iptv_mc, regenerates the policy routing rules and multicast firewall rule from the Allowed multicast networks, and updates omcproxy. WAN and LAN are left untouched. Continue?');

			// Use a centered LuCI modal instead of the browser's native
			// confirm dialog (which cannot be positioned).
			return new Promise(function(resolve, reject) {
				ui.showModal(_('IPTV'), [
					E('p', {}, msg),
					E('div', { 'class': 'button-row' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() {
								ui.hideModal();
								resolve();
							}
						}, _('Cancel')),
						' ',
						E('button', {
							'class': 'btn cbi-button cbi-button-positive important',
							'click': function() {
								ui.hideModal();
								origSave(cb, silent).then(applyIptv).then(resolve, reject);
							}
						}, _('Apply'))
					])
				]);
			});
		};

		return m.render();
	}
});
		o.depends({ enabled: '1', mode: 'wan_only', dhcp_client: '1' });
		o.depends({ enabled: '1', mode: 'bridge', lan_port: 'none', dhcp_client: '1' });