// SPDX-License-Identifier: Apache-2.0

'use strict';
'require form';
'require view';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('mcast_offload', _('Multicast offload'),
			_('Select the PPE backend that replicates IPTV multicast traffic. This page writes only mcast_offload; it never runs the IPTV bridge apply script.'));

		s = m.section(form.NamedSection, 'config', 'mcast_offload');
		s.anonymous = true;
		s.addremove = false;

		o = s.option(form.ListValue, 'backend', _('Backend'));
		o.value('0', _('off (software ipmr)'));
		o.value('1', _('l2b (default)'));
		o.value('2', _('l3 (experimental)'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'port_mask', _('Egress port mask'),
			_('PORT_AG mask in decimal. 31 matches the upstream default.'));
		o.default = '31';
		o.datatype = 'uinteger';
		o.rmempty = false;

		o = s.option(form.ListValue, 'pse_port', _('PSE egress port'),
			_('QDMA/PSE bank for the replicated multicast copies. 1 = GDM1 (lan2/3/4), 9 = GDM4 (2.5G lan1). Only one bank per FOE entry; test both on real hardware.'));
		o.value('1', _('1 - GDM1 (lan2/3/4)'));
		o.value('9', _('9 - GDM4 (2.5G lan1)'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'vlan_id', _('Multicast VLAN id (override)'),
			_('Leave empty to auto-detect: reads the IPTV plugin multicast VLAN, then the uplink VLAN device. Only set this to override. Use the multicast VLAN, not the service VLAN; if both are the same in your region, leave this empty. Shared by l2b and l3.'));
		o.datatype = 'uinteger';
		o.rmempty = true;

		return m.render();
	}
});
