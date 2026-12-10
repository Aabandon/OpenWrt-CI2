// SPDX-License-Identifier: Apache-2.0

'use strict';
'require dom';
'require fs';
'require uci';
'require view';

return view.extend({
	render: function() {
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

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('IPTV runtime status')),
			E('p', {}, _('Read-only page. Values are fetched only when you click Refresh status; this page never polls, never writes UCI and never runs iptv-apply.')),
			btn,
			out
		]);
	}
});
