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
	update_all: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_all', expect: {} }),
	rollback_honk: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_honk', expect: {} }),
	rollback_dae: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_dae', expect: {} }),
	rollback_all: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_all', expect: {} })
};

function stateText(state) {
	switch (state) {
	case 'running': return '进行中';
	case 'success': return '成功';
	case 'failed': return '失败';
	default: return '空闲';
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
			honk: E('td', { 'class': 'td' }, '—'),
			dae: E('td', { 'class': 'td' }, '—'),
			honk_backup: E('td', { 'class': 'td' }, '—'),
			dae_backup: E('td', { 'class': 'td' }, '—')
		};
		this._statusCells = statusCells;

		var checkArea = E('div', { 'id': 'daeupd-check-area' }, E('em', {}, '正在检查上游最新 release…'));
		this._checkArea = checkArea;

		var buttons = {
			check: E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function(ev) { ev.preventDefault(); self.doCheck(true); } }, '检查更新'),
			update_honk: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'honk'); } }, '更新 honk'),
			update_dae: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'dae'); } }, '更新 dae'),
			update_both: E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'both'); } }, '全部更新'),
			rollback_honk: E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'honk'); } }, '回滚 honk'),
			rollback_dae: E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'dae'); } }, '回滚 dae')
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
			E('h2', {}, 'DAE 核心更新'),
			E('div', { 'class': 'cbi-map-descr' },
				'从上游 release 下载并校验 honk-core / dae 二进制，直接替换本机核心，不需要重编固件。' +
				'这里只更新两个核心二进制，不会替换 luci-app-daeuniverse 与 init 脚本（保留本机 DNS 补丁）。'),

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
						E('td', { 'class': 'td' }, 'honk-core 当前 commit'), statusCells.honk
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'dae 当前 commit'), statusCells.dae
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'honk-core 可回滚版本'), statusCells.honk_backup
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, 'dae 可回滚版本'), statusCells.dae_backup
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
					buttons.update_both, ' ',
					buttons.rollback_honk, ' ',
					buttons.rollback_dae
				]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-top: .75em' },
					'版本门要求本机 luci-app-daeuniverse 与 release tag 中的版本一致；更新时还会比对 release 的 init 脚本。' +
					'更新当前活跃核心会重启 daeuniverse 服务，代理/DNS 会短暂中断；启动自检失败会自动回滚。')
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
		var h = cores.honk || {}, d = cores.dae || {};
		cells.active.textContent = res.active_core || '—';
		cells.luci.textContent = res.installed_luci || '未知';
		cells.honk.textContent = h.commit || '未知';
		cells.dae.textContent = d.commit || '未知';
		cells.honk_backup.textContent = h.backup_commit || '无';
		cells.dae_backup.textContent = d.backup_commit || '无';

		var job = res.job || {};
		var state = job.state || 'idle';
		this._jobStateEl.textContent = stateText(state) +
			(job.action ? '（' + job.action + ' ' + (job.core || '') + '）' : '') +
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
		var gate = !!(chk.ok && chk.core_only);
		var latest = chk.latest || {};
		var cores = st.cores || {};
		var b = this._buttons;

		b.check.disabled = this._checking;
		b.update_honk.disabled = busy || !gate || !(latest.honk && latest.honk.update);
		b.update_dae.disabled = busy || !gate || !(latest.dae && latest.dae.update);
		b.update_both.disabled = busy || !gate ||
			!((latest.honk && latest.honk.update) || (latest.dae && latest.dae.update));
		b.rollback_honk.disabled = busy || !(cores.honk && cores.honk.backup_commit);
		b.rollback_dae.disabled = busy || !(cores.dae && cores.dae.backup_commit);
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
		var latest = chk.latest || {};
		var installed = chk.installed || {};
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
		var nodes = [
			E('p', {}, [
				E('strong', {}, '最新 release：'),
				chk.tag || '未知',
				'（发布时间 ' + (chk.published_at || '未知') + '）'
			]),
			E('table', { 'class': 'table' }, rows)
		];
		if (!chk.core_only) {
			nodes.push(E('div', { 'class': 'alert-message warning' },
				'版本门未通过：' + (chk.gate_message || 'luci-app-daeuniverse 版本与 release 不一致，需重编固件')));
		} else {
			nodes.push(E('div', { 'class': 'alert-message info' },
				'版本门通过：本机 luci-app-daeuniverse ' + ((chk.luci || {}).installed || '?') + ' 与 release 一致，可只更新核心。'));
		}
		dom.content(this._checkArea, nodes);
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
		var labels = { honk: 'honk', dae: 'dae', both: 'honk 与 dae' };
		var active = st.active_core || 'honk';
		var msg;
		if (action === 'update') {
			msg = '确定从上游最新 release 更新 ' + labels[target] + ' 核心？';
			if (target === 'both' || target === active)
				msg += '\n\n更新当前活跃核心（' + active + '）会重启 daeuniverse 服务，代理/DNS 将短暂中断；启动自检失败会自动回滚。';
		} else {
			msg = '确定将 ' + labels[target] + ' 核心回滚到备份版本？';
			if (target === 'both' || target === active)
				msg += '\n\n回滚当前活跃核心会重启 daeuniverse 服务。';
		}
		if (!window.confirm(msg))
			return;
		var method = action + '_' + (target === 'both' ? 'all' : target);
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
