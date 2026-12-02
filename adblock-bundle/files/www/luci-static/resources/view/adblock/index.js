'use strict';
'require rpc';
'require view';
'require ui';

var callStatus = rpc.declare({ object: 'adblock', method: 'status' });
var callGetUser = rpc.declare({ object: 'adblock', method: 'get_user_rules' });
var callSetUser = rpc.declare({ object: 'adblock', method: 'set_user_rules', params: [ 'content' ] });
var callGetWhite = rpc.declare({ object: 'adblock', method: 'get_whitelist' });
var callSetWhite = rpc.declare({ object: 'adblock', method: 'set_whitelist', params: [ 'content' ] });
var callRestart = rpc.declare({ object: 'adblock', method: 'restart' });

function esc(s) {
	return String(s == null ? '' : s).replace(/&/g, '&amp;')
		.replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

return view.extend({
	load: function() {
		return Promise.all([ callStatus(), callGetUser(), callGetWhite() ]);
	},

	saveRules: function(ev) {
		var user = document.getElementById('adblock_user').value;
		var white = document.getElementById('adblock_white').value;
		var self = this;
		Promise.all([ callSetUser(user), callSetWhite(white) ])
			.then(function() {
				return callRestart();
			})
			.then(function() {
				ui.addNotification(null, E('p', {}, '规则已保存并生效。'), 'info');
			})
			.catch(function(e) {
				ui.addNotification(null, E('p', {}, '保存失败: ' + e), 'error');
			});
	},

	restartDnsmasq: function(ev) {
		callRestart()
			.then(function() {
				ui.addNotification(null, E('p', {}, 'dnsmasq 已重启，规则已生效。'), 'info');
			})
			.catch(function(e) {
				ui.addNotification(null, E('p', {}, '重启失败: ' + e), 'error');
			});
	},

	render: function(data) {
		var status = data[0] || {};
		var userRules = (data[1] && data[1].content) || '';
		var whiteRules = (data[2] && data[2].content) || '';

		var statusText = status.enabled
			? '<span style="color:#2b8a3e;font-weight:bold">● 已启用</span>'
			: '<span style="color:#c92a2a;font-weight:bold">● 已禁用</span>';

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', { 'name': 'content' }, 'DNS 去广告'),
			E('div', { 'class': 'cbi-map-descr' },
				'基于 dnsmasq 的 DNS 层广告拦截，当前拦截 ' + (status.rules || 0) + ' 个域名。'),

			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, '状态'),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cbi-value' }, [
						E('label', { 'class': 'cbi-value-title' }, '运行状态'),
						E('div', { 'class': 'cbi-value-field' }, statusText)
					]),
					E('div', { 'class': 'cbi-value' }, [
						E('label', { 'class': 'cbi-value-title' }, '拦截域名数'),
						E('div', { 'class': 'cbi-value-field' }, String(status.rules || 0))
					])
				])
			]),

			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, '自定义黑名单'),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cbi-map-descr' }, '每行一个域名，保存后需重启 dnsmasq 生效。'),
					E('div', { 'class': 'cbi-value' }, [
						E('label', { 'class': 'cbi-value-title' }, '屏蔽域名'),
						E('div', { 'class': 'cbi-value-field' }, [
							E('textarea', {
								'id': 'adblock_user', 'rows': 8,
								'style': 'width:100%;font-family:monospace'
							}, userRules)
						])
					])
				])
			]),

			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, '白名单'),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cbi-map-descr' }, '每行一个域名，允许其解析（覆盖黑名单）。'),
					E('div', { 'class': 'cbi-value' }, [
						E('label', { 'class': 'cbi-value-title' }, '允许域名'),
						E('div', { 'class': 'cbi-value-field' }, [
							E('textarea', {
								'id': 'adblock_white', 'rows': 8,
								'style': 'width:100%;font-family:monospace'
							}, whiteRules)
						])
					])
				])
			]),

			E('div', { 'class': 'cbi-page-actions' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-apply',
					'click': ui.createHandlerFn(this, 'saveRules')
				}, '保存设置'),
				' ',
				E('button', {
					'class': 'btn cbi-button cbi-button-action',
					'click': ui.createHandlerFn(this, 'restartDnsmasq')
				}, '重启 dnsmasq')
			])
		]);
	}
});
