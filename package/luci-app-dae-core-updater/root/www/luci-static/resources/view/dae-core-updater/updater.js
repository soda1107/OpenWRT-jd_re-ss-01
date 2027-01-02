'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

var callStatus = rpc.declare({ object: 'luci.dae-core-updater', method: 'status', expect: {} });
var callCheck = rpc.declare({ object: 'luci.dae-core-updater', method: 'check', expect: {} });
var callSetAccelerator = rpc.declare({ object: 'luci.dae-core-updater', method: 'set_accelerator', params: [ 'accelerator' ], expect: {} });
var callSetKeepRunning = rpc.declare({ object: 'luci.dae-core-updater', method: 'set_keep_running', params: [ 'keep_running' ], expect: {} });
var callActions = {
	update_honk: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_honk', expect: {} }),
	update_dae: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_dae', expect: {} }),
	update_both: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_both', expect: {} }),
	update_singbox: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_singbox', expect: {} }),
	update_all: rpc.declare({ object: 'luci.dae-core-updater', method: 'update_all', expect: {} }),
	rollback_honk: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_honk', expect: {} }),
	rollback_dae: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_dae', expect: {} }),
	rollback_singbox: rpc.declare({ object: 'luci.dae-core-updater', method: 'rollback_singbox', expect: {} })
};

if (typeof L !== 'undefined' && L && L.env && (L.env.rpctimeout == null || L.env.rpctimeout < 60)) L.env.rpctimeout = 60;
var CSS = ".du-wrap{--du-accent:#31a1a1;--du-border:rgba(128,128,128,.28);--du-muted:#999;}.du-top{display:flex;flex-wrap:wrap;gap:12px;margin:12px 0 16px;}.du-panel{flex:1 1 360px;border:1px solid var(--du-border);border-radius:10px;padding:14px 16px;box-shadow:0 1px 4px rgba(0,0,0,.06);}.du-panel-title{font-weight:600;font-size:14px;margin-bottom:10px;}.du-ctrl-row{display:flex;gap:8px;align-items:center;flex-wrap:wrap;}.du-ctrl-row input[type=text]{flex:1;min-width:200px;}.du-switch-row{display:flex;align-items:center;gap:10px;flex-wrap:wrap;}.du-switch{position:relative;display:inline-block;width:40px;height:22px;flex-shrink:0;}.du-switch input{opacity:0;width:0;height:0;margin:0;}.du-slider{position:absolute;cursor:pointer;top:0;left:0;right:0;bottom:0;background:#aaa;border-radius:22px;transition:.2s;}.du-slider:before{position:absolute;content:'';height:16px;width:16px;left:3px;bottom:3px;background:#fff;border-radius:50%;transition:.2s;}.du-switch input:checked + .du-slider{background:#31a1a1;}.du-switch input:checked + .du-slider:before{transform:translateX(18px);}.du-hint{color:var(--du-muted);font-size:12px;line-height:1.5;margin-top:8px;}.du-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(290px,1fr));gap:14px;margin-bottom:16px;}.du-card{border:1px solid var(--du-border);border-radius:12px;padding:16px;display:flex;flex-direction:column;gap:10px;box-shadow:0 2px 6px rgba(0,0,0,.06);}.du-card.running{border-top:3px solid #28a745;}.du-card.idle{border-top:3px solid #9e9e9e;}.du-card-head{display:flex;justify-content:space-between;align-items:center;gap:8px;}.du-card-title{font-size:17px;font-weight:700;}.du-badge{display:inline-flex;align-items:center;padding:2px 9px;border-radius:999px;font-size:11.5px;font-weight:600;line-height:1.5;white-space:nowrap;}.du-badge-ok{background:rgba(40,167,69,.15);color:#2ea043;}.du-badge-idle{background:rgba(128,128,128,.18);color:#999;}.du-badge-warn{background:rgba(255,152,0,.16);color:#e08600;}.du-badge-accent{background:rgba(49,161,161,.16);color:#31a1a1;}.du-meta{display:flex;flex-direction:column;gap:6px;font-size:13px;padding:10px 12px;border-radius:8px;background:rgba(128,128,128,.08);}.du-kv{display:flex;justify-content:space-between;gap:10px;align-items:baseline;}.du-kv-k{color:var(--du-muted);flex-shrink:0;}.du-kv-v{font-family:monospace;font-weight:500;text-align:right;word-break:break-all;}.du-ver-new{color:#2ea043;font-weight:700;}.du-gate{font-size:12px;line-height:1.45;padding:8px 10px;border-radius:6px;}.du-gate-ok{background:rgba(40,167,69,.1);color:#2ea043;}.du-gate-warn{background:rgba(255,152,0,.12);color:#d98200;}.du-btn-row{display:flex;flex-wrap:wrap;gap:6px;margin-top:auto;padding-top:4px;}.du-btn-row .btn{flex:1 1 auto;font-size:12.5px;padding:6px 10px;}.du-batch{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:14px;padding:12px 14px;border:1px dashed var(--du-border);border-radius:10px;}.du-job-head{display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:8px;}.du-job-log{max-height:320px;min-height:100px;overflow:auto;white-space:pre-wrap;word-break:break-all;margin:0;padding:12px;border-radius:8px;background:rgba(0,0,0,.35);color:#eee;font-size:12px;line-height:1.55;font-family:monospace;}.du-policy-preview{font-size:12px;color:#31a1a1;font-weight:600;margin-left:auto;}";

var CORE_DEFS = [
{ key: 'honk', title: 'honk-core', target: 'honk', group: 'dae' },
{ key: 'dae', title: 'dae (kdae)', target: 'dae', group: 'dae' },
{ key: 'singbox', title: 'sing-box', target: 'singbox', group: 'sb' }
];

function stateText(st) { return { running: "进行中", success: "成功", failed: "失败" }[st] || "空闲"; }
function actionText(a) { return a === 'update' ? "更新" : (a === 'rollback' ? "回滚" : (a || '')); }
function coreLabel(c) { return { honk: 'honk-core', dae: 'dae', singbox: 'sing-box', both: 'honk-core + dae', all: "全部核心" }[c] || c || ''; }
function mgrLabel(m) { return { daeuniverse: 'daeuniverse', momo: 'momo', 'sing-box': 'sing-box', none: "无托管服务运行" }[m] || m; }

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

this._accelInput = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'https://gh-proxy.com/' });
this._accelInput.value = (initialStatus && initialStatus.accelerator) ? initialStatus.accelerator : '';
var saveAccelBtn = E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function(ev) { ev.preventDefault(); self.saveAccelerator(); } }, "保存加速前缀");

this._krInput = E('input', { 'type': 'checkbox', 'change': function(ev) { self.saveKeepRunning(ev.target.checked); } });
this._krSwitchTrack = E('label', { 'class': 'du-switch' }, [ this._krInput, E('span', { 'class': 'du-slider' }) ]);
this._krText = E('strong', {}, "开启");
this._policyHint = E('div', { 'class': 'du-hint' }, '');
this._policyPreview = E('span', { 'class': 'du-policy-preview' }, '');

var policyPanel = E('div', { 'class': 'du-panel' }, [
E('div', { 'class': 'du-panel-title' }, "更新后保持运行策略"),
E('div', { 'class': 'du-switch-row' }, [ this._krSwitchTrack, E('span', {}, "开关状态：") ]),
this._policyHint
]);
var accelPanel = E('div', { 'class': 'du-panel' }, [
E('div', { 'class': 'du-panel-title' }, "GitHub 加速前缀"),
E('div', { 'class': 'du-ctrl-row' }, [ this._accelInput, saveAccelBtn ]),
E('div', { 'class': 'du-hint' }, "用于获取与下载核心包。留空保存即直连")
]);

this._cards = {};
var cardNodes = [];
CORE_DEFS.forEach(function(def) {
var badge = E('span', { 'class': 'du-badge du-badge-idle' }, 'u201');
var activeBadge = E('span', { 'class': 'du-badge du-badge-accent', 'style': 'display:none' }, "当前活跃");
var kvState = E('span', { 'class': 'du-kv-v' }, 'u201');
var kvCur = E('span', { 'class': 'du-kv-v' }, 'u201');
var kvNew = E('span', { 'class': 'du-kv-v' }, "检查中…");
var kvBk = E('span', { 'class': 'du-kv-v' }, "无");
var gateBox = E('div', { 'class': 'du-gate du-gate-ok' }, "读取状态中…");
var btnUpd = E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', def.target); } }, "更新");
var btnRb = E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', def.target); } }, "回滚");
self._cards[def.key] = { def: def, badge: badge, activeBadge: activeBadge, kvState: kvState, kvCur: kvCur, kvNew: kvNew, kvBk: kvBk, gateBox: gateBox, btnUpd: btnUpd, btnRb: btnRb, card: null };

var card = E('div', { 'class': 'du-card idle' }, [
E('div', { 'class': 'du-card-head' }, [
E('div', { 'class': 'du-card-title' }, def.title),
E('div', { 'style': 'display:flex;gap:6px;' }, [ activeBadge, badge ])
]),
E('div', { 'class': 'du-meta' }, [
E('div', { 'class': 'du-kv' }, [ E('span', { 'class': 'du-kv-k' }, "托管服务"), kvState ]),
E('div', { 'class': 'du-kv' }, [ E('span', { 'class': 'du-kv-k' }, "当前版本"), kvCur ]),
E('div', { 'class': 'du-kv' }, [ E('span', { 'class': 'du-kv-k' }, "上游最新"), kvNew ]),
E('div', { 'class': 'du-kv' }, [ E('span', { 'class': 'du-kv-k' }, "可回滚至"), kvBk ])
]),
gateBox,
E('div', { 'class': 'du-btn-row' }, [ btnUpd, btnRb ])
]);
self._cards[def.key].card = card;
cardNodes.push(card);
});

this._btnCheck = E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function(ev) { ev.preventDefault(); self.doCheck(true); } }, "检查更新");
this._btnUpdBoth = E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'both'); } }, "更新 honk+dae");
this._btnUpdAll = E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function(ev) { ev.preventDefault(); self.startAction('update', 'all'); } }, "全部更新");
this._btnRbAll = E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function(ev) { ev.preventDefault(); self.startAction('rollback', 'all'); } }, "全部回滚");

this._jobBadge = E('span', { 'class': 'du-badge du-badge-idle' }, "空闲");
this._jobMeta = E('span', { 'class': 'du-hint', 'style': 'margin:0;' }, '');
this._jobLog = E('pre', { 'class': 'du-job-log' }, "暂无任务日志");

this._content = E('div', { 'class': 'du-wrap' }, [
E('style', {}, CSS),
E('div', { 'style': 'display:flex;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:4px;' }, [
E('h2', { 'style': 'margin:0;' }, "核心更新中心"),
E('span', { 'class': 'du-badge du-badge-accent' }, 'honk-core __DOT__ dae __DOT__ sing-box')
]),
E('div', { 'class': 'cbi-map-descr', 'style': 'margin-bottom:8px;' }, "从上游拉取并校验核心二进制无需重编固件。按上方策略决定是否保持运行"),
E('div', { 'class': 'du-top' }, [ policyPanel, accelPanel ]),
E('div', { 'class': 'du-batch' }, [
E('strong', { 'style': 'margin-right:4px;font-size:13px;' }, "批量操作"),
this._btnCheck, this._btnUpdBoth, this._btnUpdAll, this._btnRbAll, this._policyPreview
]),
E('div', { 'class': 'du-grid' }, cardNodes),
E('div', { 'class': 'du-panel' }, [
E('div', { 'class': 'du-job-head' }, [
E('div', { 'style': 'display:flex;align-items:center;gap:10px;' }, [ E('strong', {}, "最近任务"), this._jobBadge ]),
this._jobMeta
]),
this._jobLog
])
]);

this.applyStatus(this._status);
this.refreshButtons();
poll.add(function() { return self.pollStatus(); }, 2);
this.doCheck(false);
return this._content;
},

pollStatus: function() {
var self = this;
if (this._pollBusy) return Promise.resolve();
this._pollBusy = true;
return callStatus().then(function(res) {
self._pollBusy = false;
self.applyStatus(res);
}, function() { self._pollBusy = false; });
},

applyStatus: function(res) {
if (!res || !res.ok) {
if (!this._statusErrorShown) {
this._statusErrorShown = true;
ui.addNotification(null, E('p', {}, "读取失败：" + ((res && res.error) || "未知")), 'danger');
}
return;
}
this._statusErrorShown = false;
this._status = res;

var krOn = String(res.keep_running || '1') !== '0';
this._krInput.checked = krOn;
this._krText.textContent = krOn ? "开启" : "关闭仅替换文件";
this._policyHint.textContent = krOn ? "运行中的更新后重启保持运行未运行的只替换二进制保持未启动" : "所有核心只替换二进制运行中的服务不重启";

var cores = res.cores || {};
var self = this;
CORE_DEFS.forEach(function(def) {
var info = def.key === 'singbox' ? (res.singbox || {}) : (cores[def.key] || {});
var c = self._cards[def.key];
var isRun = info.state === 'running';
c.card.className = 'du-card ' + (isRun ? 'running' : 'idle');
c.badge.className = 'du-badge ' + (isRun ? 'du-badge-ok' : 'du-badge-idle');
c.badge.textContent = (isRun ? 'u25c' : 'u25c') + ' ' + (isRun ? "运行中" : "未运行");

var mgr = info.manager || 'none';
var mt = mgrLabel(mgr);
if (!isRun && mgr !== 'none') mt += ' ' + "未运行";
c.kvState.textContent = mt;

if (def.group === 'dae') {
c.activeBadge.style.display = (res.active_core || 'honk') === def.key ? '' : 'none';
c.kvCur.textContent = info.commit || "未知";
c.kvBk.textContent = info.backup_commit || "无";
} else {
c.activeBadge.style.display = 'none';
c.kvCur.textContent = info.version || "未安装";
c.kvBk.textContent = info.backup_version || "无";
}
});

var job = res.job || {};
var st = job.state || 'idle';
this._jobBadge.className = 'du-badge ' + (st === 'running' ? 'du-badge-warn' : (st === 'success' ? 'du-badge-ok' : 'du-badge-idle'));
this._jobBadge.textContent = stateText(st) + (job.action ? ' __DOT__ ' + actionText(job.action) + ' ' + coreLabel(job.core) : '');
this._jobMeta.textContent = job.message || '';
this._jobLog.textContent = job.log || "暂无任务日志";

if (this._jobRunning && st !== 'running') {
this._jobRunning = false;
ui.addNotification(null, E('p', {}, st === 'success' ? "操作完成" : "操作失败：" + (job.message || '')), st === 'success' ? 'info' : 'danger');
this.doCheck(false);
} else if (st === 'running') {
this._jobRunning = true;
}

this.refreshGateBoxes();
this.refreshButtons();
},

refreshGateBoxes: function() {
if (!this._cards) return;
var chk = this._check || {};
var dae = chk.daeuniverse || {};
var sb = chk.singbox || {};
var latestD = dae.latest || {};
var self = this;

CORE_DEFS.forEach(function(def) {
var c = self._cards[def.key];
if (self._checking && !self._check) {
c.kvNew.textContent = "检查中…";
c.gateBox.className = 'du-gate du-gate-ok';
c.gateBox.textContent = "获取上游信息中…";
return;
}
if (def.group === 'dae') {
var info = latestD[def.key] || {};
if (dae.ok && info.date) {
c.kvNew.textContent = info.date + ' / ' + info.commit;
c.kvNew.className = 'du-kv-v' + (info.update ? ' du-ver-new' : '');
} else {
c.kvNew.textContent = "获取失败";
c.kvNew.className = 'du-kv-v';
}
if (dae.ok) {
c.gateBox.className = 'du-gate ' + (dae.core_only ? 'du-gate-ok' : 'du-gate-warn');
c.gateBox.textContent = dae.core_only
? ('__CHECK__ ' + "LuCI版本门通过" + ' (' + ((dae.luci || {}).installed || '') + ')')
: ('__WARN__ ' + (dae.gate_message || "版本门未通过"));
} else {
c.gateBox.className = 'du-gate du-gate-warn';
c.gateBox.textContent = '__WARN__ ' + (dae.error || self._checkError || "尚未检查");
}
} else {
if (sb.ok) {
c.kvNew.textContent = (sb.latest || {}).version || sb.version || 'u201';
c.kvNew.className = 'du-kv-v' + (sb.update ? ' du-ver-new' : '');
c.gateBox.className = 'du-gate du-gate-ok';
c.gateBox.textContent = sb.message || '';
} else {
c.kvNew.textContent = "获取失败";
c.kvNew.className = 'du-kv-v';
c.gateBox.className = 'du-gate du-gate-warn';
c.gateBox.textContent = '__WARN__ ' + (sb.error || self._checkError || "尚未检查");
}
}
});
},

refreshButtons: function() {
if (!this._cards) return;
var st = this._status || {};
var chk = this._check || {};
var busy = this._checking || ((st.job || {}).state === 'running');
var cores = st.cores || {};
var sbSt = st.singbox || {};

var dae = chk.daeuniverse || {};
var daeOk = !!(chk.ok && dae.ok);
var gate = daeOk && !!dae.core_only;
var latest = dae.latest || {};
var hu = !!(latest.honk && latest.honk.update);
var du = !!(latest.dae && latest.dae.update);
var sbOk = !!(chk.ok && sb.ok);
var sbU = !!(sbOk && sb.update);

this._btnCheck.disabled = this._checking;
this._btnCheck.textContent = this._checking ? "检查中…" : "检查更新";
this._cards.honk.btnUpd.disabled = busy || !gate || !hu;
this._cards.dae.btnUpd.disabled = busy || !gate || !du;
this._cards.singbox.btnUpd.disabled = busy || !sbU;
this._cards.honk.btnRb.disabled = busy || !(cores.honk && cores.honk.backup_commit);
this._cards.dae.btnRb.disabled = busy || !(cores.dae && cores.dae.backup_commit);
this._cards.singbox.btnRb.disabled = busy || !sbSt.backup_version;

this._btnUpdBoth.disabled = busy || !gate || !(hu || du);
this._btnUpdAll.disabled = busy || !((gate && (hu || du)) || sbU);
this._btnRbAll.disabled = busy || !((cores.honk && cores.honk.backup_commit) || (cores.dae && cores.dae.backup_commit) || sbSt.backup_version);

var krOn = String(st.keep_running || '1') !== '0';
this._policyPreview.textContent = krOn ? "运行中保持运行未运行保持未运行" : "仅替换不重启";
},

doCheck: function(notify) {
var self = this;
if (this._checking) return Promise.resolve();
this._checking = true;
this._checkError = null;
this.refreshGateBoxes();
this.refreshButtons();
return callCheck().then(function(res) {
self._checking = false;
if (!res || res.ok === false) {
self._check = null;
self._checkError = (res && res.error) || "检查失败";
if (notify) ui.addNotification(null, E('p', {}, "检查失败" + ': ' + self._checkError), 'danger');
} else {
self._check = res;
}
self.refreshGateBoxes();
self.refreshButtons();
}, function(err) {
self._checking = false;
self._check = null;
self._checkError = 'RPC: ' + ((err && err.message) || err);
self.refreshGateBoxes();
self.refreshButtons();
if (notify) ui.addNotification(null, E('p', {}, self._checkError), 'danger');
});
},

saveAccelerator: function() {
var self = this;
var val = String(this._accelInput.value || '').trim();
if (val && !/^https?:\/\//i.test(val)) {
ui.addNotification(null, E('p', {}, "需以 http://开头"), 'warning');
return;
}
callSetAccelerator(val).then(function(res) {
if (!res || res.ok !== true) {
ui.addNotification(null, E('p', {}, "保存失败" + ((res && res.error) || '')), 'danger');
return;
}
self._accelInput.value = res.accelerator || '';
ui.addNotification(null, E('p', {}, "已保存加速设置"), 'info');
self._check = null;
self.doCheck(false);
}).catch(function(err) {
ui.addNotification(null, E('p', {}, 'RPC: ' + ((err && err.message) || err)), 'danger');
});
},

saveKeepRunning: function(on) {
var self = this;
callSetKeepRunning(on ? '1' : '0').then(function(res) {
if (!res || res.ok !== true) {
ui.addNotification(null, E('p', {}, "保存失败"), 'danger');
self._krInput.checked = !on;
return;
}
self._status.keep_running = res.keep_running || (on ? '1' : '0');
self.applyStatus(self._status);
ui.addNotification(null, E('p', {}, on ? "已开启保持运行" : "已关闭仅替换不重启"), 'info');
}).catch(function(err) {
self._krInput.checked = !on;
ui.addNotification(null, E('p', {}, 'RPC: ' + ((err && err.message) || err)), 'danger');
});
},

startAction: function(action, target) {
var self = this;
var st = this._status || {};
if ((st.job || {}).state === 'running') {
ui.addNotification(null, E('p', {}, "已有任务正在执行"), 'warning');
return;
}
var names = { honk: 'honk-core', dae: 'dae', both: 'honk-core + dae', singbox: 'sing-box', all: "全部核心" };
var krOn = String(st.keep_running || '1') !== '0';
var msg = actionText(action) + ' [' + (names[target] || target) + ']?\n\n';
msg += krOn ? "策略运行中重启保持运行未运行保持未运行" : "策略只替换不重启服务";
if (!window.confirm(msg)) return;

callActions[action + '_' + target]().then(function(res) {
if (!res || !res.started) {
ui.addNotification(null, E('p', {}, "任务启动失败" + ((res && res.error) || '')), 'danger');
return;
}
self._jobRunning = true;
self._jobBadge.className = 'du-badge du-badge-warn';
self._jobBadge.textContent = "进行中";
self.refreshButtons();
self.pollStatus();
}).catch(function(err) {
ui.addNotification(null, E('p', {}, 'RPC: ' + ((err && err.message) || err)), 'danger');
});
}
});
