'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

var callStatus = rpc.declare({ object: 'luci.dae-core-updater', method: 'status', expect: {} });
var callCheck = rpc.declare({ object: 'luci.dae-core-updater', method: 'check', expect: {} });
var callActions = {
	update_honk: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_honk', expect: {} }),
	update_dae: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_dae', expect: {} }),
	update_clash: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_clash', expect: {} }),
	update_all: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_all', expect: {} }),
	rollback_honk: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_honk', expect: {} }),
	rollback_dae: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_dae', expect: {} }),
	rollback_clash: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_clash', expect: {} })
};

function stateText(state) {
	switch (state) {
	case 'running': return '进行中';
	case 'success': return '成功';
	case 'failed': return '失败';
	default: return '空闲';
	}
}

function actionText(action) {
	switch (action) {
	case 'update': return '更新';
	case 'rollback': return '回滚';
	default: return action || '';
	}
}

function coreLabel(core) {
	switch (core) {
	case 'honk': return 'honk-core';
	case 'dae': return 'dae';
	case 'clash': return 'clash-rs';
	case 'both': return 'honk-core、dae';
	case 'all': return 'honk-core、dae、clash-rs';
	default: return core || '';
	}
}

function clashRelationText(relation) {
	switch (relation) {
	case 'same': return '已是最新';
	case 'newer': return '可更新';
	case 'older': return '本地较新（更新将回退到 release）';
	case 'unknown': return '可安装';
	default: return '—';
	}
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return callStatus().catch(function(err) {
			return { ok: false, error: (err && err.message) ? err.message : String(err) };
		});
	},

	render: function(initialStatus) {
		var self = this;
		this._status = initialStatus || {};
		this._check = null;
		this._checkError = null;
		this._checking = false;
		this._pollBusy = false;
		this._jobRunning = false;
		this._statusErrorShown = false;

		var statusCells = {
			active: E('td', { 'class': 'td' }, '—'),
			luci: E('td', { 'class': 'td' }, '—'),
			nikki: E('td', { 'class': 'td' }, '—'),
			honk: E('td', { 'class': 'td' }, '—'),
			dae: E('td', { 'class': 'td' }, '—'),
			clash: E('td', { 'class': 'td' }, '—'),
			honk_backup: E('td', { 'class': 'td' }, '—'),
			dae_backup: E('td', { 'class': 'td' }, '—'),
			clash_backup: E('td', { 'class': 'td' }, '—')
		};
		this._statusCells = statusCells;

		var checkArea = E('div', { 'id': 'daeupd-check-area' }, E('em', {}, '正在检查上游最新 release…'));
		this._checkArea = checkArea;

		var buttons = {
			check: E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function(ev) { ev.preventDefault(); self.doCheck(true); } }, '检查更新'),
			update_honk: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'honk'); } }, '更新 honk'),
			update_dae: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'dae'); } }, '更新 dae'),
			update_clash: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'clash'); } }, '更新 clash-rs'),
			update_all: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'all'); } }, '全部更新'),
			rollback_honk: E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'honk'); } }, '回滚 honk'),
			rollback_dae: E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'dae'); } }, '回滚 dae'),
			rollback_clash: E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'clash'); } }, '回滚 clash-rs')
		};
		this._buttons = buttons;

		var jobState = E('span', { 'id': 'daeupd-job-state' }, '—');
		var jobLog = E('pre', {
			'id': 'daeupd-job-log',
			'style': 'max-height: 360px; overflow: auto; white-space: pre-wrap; word-break: break-all; margin: 0;'
		}, '');
		this._jobStateEl = jobState;
		this._jobLogEl = jobLog;

		var content = E('div', {}, [
			E('h2', {}, '代理核心更新'),
			E('div', { 'class': 'cbi-map-descr' },
				'从上游 release 下载并校验 honk-core / dae（QiuSimons/luci-app-daeuniverse）与 ' +
				'clash-rs（CHKayanami/clash-rs，按当前变体 minimal / standard 下载 aarch64 musl 预编译包）二进制，直接替换本机核心，不需要重编固件。' +
				'这里只更新核心二进制，不会替换 luci-app-daeuniverse、nikki-rs 与 init 脚本（保留本机 DNS 补丁）。'),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '当前状态'),
				E('table', { 'class': 'table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td', 'width': '30%' }, '活跃核心'), statusCells.active
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'luci-app-daeuniverse（固件）'), statusCells.luci
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'nikki-rs（固件）'), statusCells.nikki
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'honk-core 当前 commit'), statusCells.honk
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'dae 当前 commit'), statusCells.dae
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'clash-rs 当前版本'), statusCells.clash
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'honk-core 可回滚版本'), statusCells.honk_backup
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'dae 可回滚版本'), statusCells.dae_backup
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'clash-rs 可回滚版本'), statusCells.clash_backup
					])
				])
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '上游最新版本'),
				checkArea,
				E('div', { 'style': 'margin-top: 1em' }, [
					buttons.check, ' ',
					buttons.update_honk, ' ',
					buttons.update_dae, ' ',
					buttons.update_clash, ' ',
					buttons.update_all, ' ',
					buttons.rollback_honk, ' ',
					buttons.rollback_dae, ' ',
					buttons.rollback_clash
				]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-top: .75em' },
					'daeuniverse 组的版本门要求本机 luci-app-daeuniverse 与对应 release 中的版本一致，更新时还会比对 release 的 init 脚本；' +
					'clash-rs 直接取 CHKayanami/clash-rs release 的预编译二进制（保持当前 minimal / standard 变体），不做固件版本门。' +
					'更新当前活跃核心会重启 daeuniverse 服务，更新 clash-rs 会重启正在运行的 nikki-rs 服务，代理/DNS 会短暂中断；启动自检失败会自动回滚。')
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', { 'style': 'display: flex; gap: .35em; align-items: center;' }, [
					E('span', {}, '最近一次任务：'), jobState
				]),
				jobLog
			])
		]);

		this._content = content;
		this.applyStatus(this._status);
		poll.add(function() { return self.pollStatus(); }, 2);
		this.doCheck(false);
		return content;
	},

	applyStatus: function(res) {
		if (!res || !res.ok) {
			if (!this._statusErrorShown) {
				this._statusErrorShown = true;
				ui.addNotification(null, E('p', {}, '读取状态失败：' + ((res && res.error) || '未知错误')), 'danger');
			}
			return;
		}
		this._statusErrorShown = false;
		this._status = res;

		var cells = this._statusCells;
		var cores = res.cores || {};
		var h = cores.honk || {}, d = cores.dae || {}, c = cores.clash || {};
		cells.active.textContent = res.active_core || '—';
		cells.luci.textContent = res.installed_luci || '未知';
		cells.nikki.textContent = res.installed_nikki || '未知';
		cells.honk.textContent = h.commit || '未知';
		cells.dae.textContent = d.commit || '未知';
		cells.clash.textContent = c.version ? (c.version + (c.variant ? '（' + c.variant + '）' : '')) : '未检测到';
		cells.honk_backup.textContent = h.backup_commit || '无';
		cells.dae_backup.textContent = d.backup_commit || '无';
		cells.clash_backup.textContent = c.backup_version || '无';

		var job = res.job || {};
		var state = job.state || 'idle';
		this._jobStateEl.textContent = stateText(state) +
			(job.action ? '（' + actionText(job.action) + ' ' + coreLabel(job.core) + '）' : '') +
			(job.message ? ' — ' + job.message : '');
		this._jobLogEl.textContent = job.log || '';

		var running = (state === 'running');
		if (this._jobRunning && !running) {
			this._jobRunning = false;
			ui.addNotification(null, E('p', {},
				state === 'success' ? '核心任务已完成。' : '核心任务失败：' + (job.message || '未知原因')),
				state === 'success' ? 'info' : 'danger');
			this.doCheck(false);
		} else if (running) {
			this._jobRunning = true;
		}
		this.refreshButtons();
	},

	pollStatus: function() {
		var self = this;
		if (this._pollBusy) return Promise.resolve();
		this._pollBusy = true;
		return callStatus().then(function(res) {
			self._pollBusy = false;
			self.applyStatus(res);
		}, function() {
			self._pollBusy = false;
		});
	},

	refreshButtons: function() {
		var st = this._status || {};
		var chk = this._check || {};
		var job = st.job || {};
		var busy = (job.state === 'running');
		var cores = st.cores || {};
		var b = this._buttons;

		var dae = chk.daeuniverse || {};
		var clash = chk.clash || {};
		var daeOk = !!(chk.ok && dae.ok);
		var clashOk = !!(chk.ok && clash.ok);
		var dlatest = dae.latest || {};
		var honkUpd = !!(dlatest.honk && dlatest.honk.update);
		var daeUpd = !!(dlatest.dae && dlatest.dae.update);
		var clashUpd = !!(clash.latest && clash.latest.update);
		var daeGate = daeOk && !!dae.core_only;
		var clashGate = clashOk && !!clash.core_only;

		b.check.disabled = this._checking;
		b.update_honk.disabled = busy || !daeGate || !honkUpd;
		b.update_dae.disabled = busy || !daeGate || !daeUpd;
		b.update_clash.disabled = busy || !clashGate || !clashUpd;

		var daeBlocked = daeOk && !dae.core_only && (honkUpd || daeUpd);
		var clashBlocked = clashOk && !clash.core_only && clashUpd;
		var daeCan = daeGate && (honkUpd || daeUpd);
		var clashCan = clashGate && clashUpd;
		b.update_all.disabled = busy || !daeOk || !clashOk ||
			daeBlocked || clashBlocked || !(daeCan || clashCan);

		b.rollback_honk.disabled = busy || !(cores.honk && cores.honk.backup_commit);
		b.rollback_dae.disabled = busy || !(cores.dae && cores.dae.backup_commit);
		b.rollback_clash.disabled = busy || !(cores.clash && cores.clash.backup_version);
	},

	renderDaeuniverseCheck: function(dae) {
		var nodes = [E('h4', { 'style': 'margin: 1em 0 .5em' }, 'daeuniverse（honk-core / dae）')];
		if (!dae || !dae.ok) {
			nodes.push(E('div', { 'class': 'alert-message danger' },
				'检查 daeuniverse 更新失败：' + ((dae && dae.error) || '未知错误')));
			return E('div', {}, nodes);
		}
		var latest = dae.latest || {};
		var installed = dae.installed || {};
		var rows = [
			E('tr', { 'class': 'tr' }, [
				E('th', { 'class': 'th' }, '核心'),
				E('th', { 'class': 'th' }, '本机'),
				E('th', { 'class': 'th' }, '上游'),
				E('th', { 'class': 'th' }, '说明')
			])
		];
		['honk', 'dae'].forEach(function(core) {
			var cur = installed[core] || '未知';
			var info = latest[core] || {};
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, core),
				E('td', { 'class': 'td' }, cur),
				E('td', { 'class': 'td' }, info.commit ? (info.date + ' / ' + info.commit) : '未知'),
				E('td', { 'class': 'td' }, info.update ? '可更新' : '已是最新')
			]));
		});
		nodes.push(E('p', {}, [
			E('strong', {}, '最新 release：'),
			dae.release_url ? E('a', { 'href': dae.release_url, 'target': '_blank', 'rel': 'noopener noreferrer' }, dae.tag || '未知') : (dae.tag || '未知'),
			'（发布时间 ' + (dae.published_at || '未知') + '）'
		]));
		nodes.push(E('table', { 'class': 'table' }, rows));
		if (!dae.core_only) {
			nodes.push(E('div', { 'class': 'alert-message warning' },
				'版本门未通过：' + (dae.gate_message || 'luci-app-daeuniverse 版本与 release 不一致，需重编固件')));
		} else {
			nodes.push(E('div', { 'class': 'alert-message info' },
				'版本门通过：本机 luci-app-daeuniverse ' + ((dae.luci || {}).installed || '?') + ' 与 release 一致，可只更新核心。'));
		}
		return E('div', {}, nodes);
	},

	renderClashCheck: function(clash) {
		var nodes = [E('h4', { 'style': 'margin: 1em 0 .5em' }, 'nikki-rs（clash-rs）')];
		if (!clash || !clash.ok) {
			nodes.push(E('div', { 'class': 'alert-message danger' },
				'检查 clash-rs 更新失败：' + ((clash && clash.error) || '未知错误')));
			return E('div', {}, nodes);
		}
		var latest = clash.latest || {};
		var installed = clash.installed || {};
		var rows = [
			E('tr', { 'class': 'tr' }, [
				E('th', { 'class': 'th' }, '核心'),
				E('th', { 'class': 'th' }, '本机'),
				E('th', { 'class': 'th' }, '上游'),
				E('th', { 'class': 'th' }, '说明')
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'clash-rs'),
				E('td', { 'class': 'td' }, installed.clash || '未检测到'),
				E('td', { 'class': 'td' }, latest.version ? (latest.version + (latest.variant ? '（' + latest.variant + '）' : '')) : '未知'),
				E('td', { 'class': 'td' }, clashRelationText(latest.relation))
			])
		];
		nodes.push(E('p', {}, [
			E('strong', {}, '最新 release：'),
			clash.release_url ? E('a', { 'href': clash.release_url, 'target': '_blank', 'rel': 'noopener noreferrer' }, clash.tag || '未知') : (clash.tag || '未知'),
			'（发布时间 ' + (clash.published_at || '未知') + '）'
		]));
		nodes.push(E('table', { 'class': 'table' }, rows));
		if (!clash.core_only) {
			nodes.push(E('div', { 'class': 'alert-message warning' },
				'版本门未通过：' + (clash.gate_message || '无法更新')));
		} else {
			nodes.push(E('div', { 'class': 'alert-message info' },
				clash.gate_message || ('直接来自 ' + (clash.release_url || 'clash-rs release') + ' 的预编译二进制')));
		}
		return E('div', {}, nodes);
	},

	refreshCheckArea: function() {
		if (this._checking) {
			dom.content(this._checkArea, E('em', {}, '正在检查上游最新 release…'));
			return;
		}
		if (this._checkError) {
			dom.content(this._checkArea, E('div', { 'class': 'alert-message danger' }, '检查更新失败：' + this._checkError));
			return;
		}
		var chk = this._check;
		if (!chk || !chk.ok) {
			dom.content(this._checkArea, E('em', {}, '尚未检查'));
			return;
		}
		dom.content(this._checkArea, [
			this.renderDaeuniverseCheck(chk.daeuniverse || {}),
			this.renderClashCheck(chk.clash || {})
		]);
	},

	doCheck: function(notify) {
		var self = this;
		if (this._checking) return;
		this._checking = true;
		this._checkError = null;
		this.refreshCheckArea();
		this.refreshButtons();
		callCheck().then(function(res) {
			self._checking = false;
			if (!res || res.ok === false) {
				self._check = null;
				self._checkError = (res && res.error) || '检查失败';
				if (notify)
					ui.addNotification(null, E('p', {}, '检查更新失败：' + self._checkError), 'danger');
			} else {
				self._check = res;
			}
			self.refreshCheckArea();
			self.refreshButtons();
		}, function(err) {
			self._checking = false;
			self._check = null;
			self._checkError = '请求失败：' + ((err && err.message) || err);
			self.refreshCheckArea();
			self.refreshButtons();
			if (notify)
				ui.addNotification(null, E('p', {}, self._checkError), 'danger');
		});
	},

	startAction: function(action, target) {
		var self = this;
		var st = this._status || {};
		if (((st.job || {}).state) === 'running') {
			ui.addNotification(null, E('p', {}, '已有任务在运行，请等待结束。'), 'warning');
			return;
		}
		var labels = { honk: 'honk-core', dae: 'dae', clash: 'clash-rs', all: 'honk-core、dae 与 clash-rs' };
		var active = st.active_core || 'honk';
		var chk = this._check || {};
		var clashChk = chk.clash || {};
		var clashLatest = clashChk.latest || {};
		var msg;
		if (action === 'update') {
			msg = '确定从上游最新 release 更新 ' + labels[target] + ' 核心？';
			var warn = [];
			if (target === 'all' || target === active) {
				warn.push('更新当前活跃核心（' + active + '）会重启 daeuniverse 服务，代理/DNS 将短暂中断；启动自检失败会自动回滚。');
			}
			if (target === 'clash' || target === 'all') {
				var cv = clashLatest.variant || (clashChk.installed || {}).variant || 'minimal';
				warn.push('将从 CHKayanami/clash-rs 更新 clash-rs 的 ' + cv + ' 变体；更新会重启正在运行的 nikki-rs 服务，代理将短暂中断；启动自检失败会自动回滚。');
				if (clashLatest.relation === 'older') {
					warn.push('注意：本机 clash-rs ' + ((clashChk.installed || {}).clash || '?') +
						' 高于 release 的 ' + (clashLatest.version || '?') + '，此操作会回退到 release 版本。');
				}
			}
			if (warn.length)
				msg += '\n\n' + warn.join('\n');
		} else {
			msg = '确定将 ' + labels[target] + ' 核心回滚到备份版本？';
			if (target === 'all' || target === active)
				msg += '\n\n回滚当前活跃核心会重启 daeuniverse 服务。';
			if (target === 'clash' || target === 'all')
				msg += '\n回滚 clash-rs 会重启正在运行的 nikki-rs 服务。';
		}
		if (!window.confirm(msg))
			return;
		var method = action + '_' + target;
		callActions[method]().then(function(res) {
			if (!res || !res.started) {
				ui.addNotification(null, E('p', {}, '任务启动失败：' + ((res && res.error) || '未知错误')), 'danger');
				return;
			}
			self._jobRunning = true;
			self.applyStatus(Object.assign({}, self._status, {
				job: { state: 'running', action: action, core: target, message: '', log: '' }
			}));
			self.pollStatus();
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, '请求失败：' + ((err && err.message) || err)), 'danger');
		});
	}
});
