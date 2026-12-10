// SPDX-License-Identifier: Apache-2.0

'use strict';
'require form';
'require fs';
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
		var tabs, panes, wrap, m, s, o, currentPort, lanPorts;

		wrap = E('div', { 'class': 'iptv-tabs' });
		tabs = E('ul', { 'class': 'cbi-tabmenu iptv-tabmenu' });
		panes = E('div', { 'class': 'iptv-tabpanes' });

		var tabDefs = [];

		function addTab(title, nodePromise) {
			tabDefs.push({ title: title, promise: Promise.resolve(nodePromise) });
		}

		function buildTabs(nodes) {
			nodes.forEach(function(node, idx) {
				var li = E('li', {
					'style': 'display:inline-block;padding:6px 14px;cursor:pointer;' +
					         'margin-right:4px;background:#e8e8e8;border:1px solid #ccc;' +
					         'border-bottom:none;border-radius:4px 4px 0 0;font-weight:bold'
				}, _(tabDefs[idx].title));
				var pane = E('div', {
					'class': 'iptv-tabpane',
					'style': 'display:' + (idx === 0 ? 'block' : 'none') + ';padding:12px 0'
				}, node);
				li.addEventListener('click', function() {
					for (var i = 0; i < tabDefs.length; i++) {
						var isActive = (i === idx);
						tabs.childNodes[i].style.background = isActive ? '#fff' : '#e8e8e8';
						tabs.childNodes[i].style.fontWeight = isActive ? 'bold' : 'normal';
						panes.childNodes[i].style.display = isActive ? 'block' : 'none';
					}
				});
				if (idx === 0) {
					li.style.background = '#fff';
				}
				tabs.appendChild(li);
				panes.appendChild(pane);
			});
		}

		/* ---- Tab 1: IPTV main configuration (from config.js) ---- */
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

		addTab('IPTV', m.render());

		/* ---- Tab 2: multicast offload (from offload.js) ---- */
		var m2, s2, o2;

		m2 = new form.Map('mcast_offload', _('Multicast offload'),
			_('Select the PPE backend that replicates IPTV multicast traffic. This page writes only mcast_offload; it never runs the IPTV bridge apply script.'));

		s2 = m2.section(form.NamedSection, 'config', 'mcast_offload');
		s2.anonymous = true;
		s2.addremove = false;

		o2 = s2.option(form.ListValue, 'backend', _('Backend'));
		o2.value('0', _('off (software ipmr)'));
		o2.value('1', _('l2b (default)'));
		o2.value('2', _('l3 (experimental)'));
		o2.default = '1';
		o2.rmempty = false;

		o2 = s2.option(form.Value, 'port_mask', _('Egress port mask'),
			_('PORT_AG mask in decimal. 31 matches the upstream default.'));
		o2.default = '31';
		o2.datatype = 'uinteger';
		o2.rmempty = false;

		o2 = s2.option(form.ListValue, 'pse_port', _('PSE egress port'),
			_('QDMA/PSE bank for the replicated multicast copies. 1 = GDM1 (lan2/3/4), 9 = GDM4 (2.5G lan1). Only one bank per FOE entry; test both on real hardware.'));
		o2.value('1', _('1 - GDM1 (lan2/3/4)'));
		o2.value('9', _('9 - GDM4 (2.5G lan1)'));
		o2.default = '1';
		o2.rmempty = false;

		o2 = s2.option(form.Value, 'vlan_id', _('Multicast VLAN id (override)'),
			_('Leave empty to auto-detect: reads the IPTV plugin multicast VLAN, then the uplink VLAN device. Only set this to override. Use the multicast VLAN, not the service VLAN; if both are the same in your region, leave this empty. Shared by l2b and l3.'));
		o2.datatype = 'uinteger';
		o2.rmempty = true;

		addTab('Multicast offload', m2.render());

		/* ---- Tab 3: read-only runtime status (from status.js) ---- */
		var out, btn;

		out = E('pre', {
			'class': 'cbi-section',
			'style': 'white-space:pre-wrap;font-family:monospace;line-height:1.5'
		}, _('Click "Refresh status" to read the current runtime state.'));

		btn = E('button', {
			'class': 'cbi-button cbi-button-action'
		}, _('Refresh status'));

		btn.addEventListener('click', function() {
			btn.disabled = true;
			out.textContent = _('Reading...');

			return Promise.all([
				L.resolveDefault(uci.load('omcproxy'), null),
				L.resolveDefault(uci.load('mcast_offload'), null),
				L.resolveDefault(uci.load('iptv'), null),
				fs.lines('/proc/net/ip_mr_cache'),
				fs.lines('/sys/kernel/debug/airoha_mcast/status'),
				L.resolveDefault(fs.exec('nft', ['list', 'ruleset']), null)
			]).then(function(r) {
				var lines = [], nft = r[5], hit;

				lines.push('== configured (UCI, read-only) ==');
				lines.push('omcproxy uplink      : ' + (uci.get_first('omcproxy', 'proxy', 'uplink') || '-'));
				lines.push('omcproxy igmp_uplink : ' + (uci.get_first('omcproxy', 'proxy', 'igmp_uplink') || '-'));
				lines.push('omcproxy downlink    : ' + (uci.get_first('omcproxy', 'proxy', 'downlink') || '-'));
				lines.push('iptv enabled         : ' + (uci.get('iptv', 'config', 'enabled') || '-'));
				lines.push('offload backend      : ' + (uci.get('mcast_offload', 'config', 'backend') || '-') + '  (0=off 1=l2b 2=l3)');
				lines.push('offload port_mask    : ' + (uci.get('mcast_offload', 'config', 'port_mask') || '-'));
				lines.push('offload vlan_id      : ' + (uci.get('mcast_offload', 'config', 'vlan_id') || '(auto)'));

				lines.push('');
				lines.push('== PPE offload status ==');
				lines = lines.concat(r[4].length ? r[4] : [ _('unavailable (debugfs node missing or ACL restricted)') ]);

				lines.push('');
				lines.push('== MFC (ip_mr_cache) ==');
				lines = lines.concat(r[3].length ? r[3] : [ _('unavailable (no MFC entries or ACL restricted)') ]);

				lines.push('');
				lines.push('== multicast firewall counters ==');
				if (nft && typeof nft.stdout === 'string') {
					hit = nft.stdout.split('\n').filter(function(l) {
						return l.indexOf('224.0.0.0/4') >= 0 ||
						       l.indexOf('Allow-Multicast-UDP') >= 0;
					});
					lines = lines.concat(hit.length ? hit : [ '(no matching rule found)' ]);
				} else {
					lines.push(_('unavailable (rpcd file/exec ACL restricts command execution)'));
					lines.push(_('Run over SSH: nft list ruleset | grep -E "224\\.0\\.0\\.0/4|Allow-Multicast-UDP"'));
				}

				lines.push('');
				lines.push(_('Diagnostics over SSH:'));
				lines.push('  sh /tmp/mcast-offload-probe.sh 12');
				lines.push('  cat /proc/net/ip_mr_cache');
				lines.push('  cat /sys/kernel/debug/airoha_mcast/status');

				out.textContent = lines.join('\n');
			}).catch(function(e) {
				out.textContent = _('Read failed: ') + e.message;
			}).then(function() {
				btn.disabled = false;
			});
		});

		addTab('IPTV status', E('div', { 'class': 'iptv-status-pane' }, [
			E('h2', {}, _('IPTV runtime status')),
			E('p', {}, _('Read-only page. Values are fetched only when you click Refresh status; this page never polls, never writes UCI and never runs iptv-apply.')),
			btn,
			out
		]));

		wrap.appendChild(tabs);
		wrap.appendChild(panes);

		return Promise.all(tabDefs.map(function(t) { return t.promise; }))
			.then(function(nodes) {
				buildTabs(nodes);
				return wrap;
			});
	}
});
