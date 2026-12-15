// FitTime iPhone App 注入网页的原生桥（WKUserScript，在页面脚本之前运行）。网页里用 window.FitTimeIOS 调，
// 消息都发到 App 的 "ft" 通道（WebViewController.swift 处理）。网页的测试 tests/e2e/iosapp.mjs 也注入这个文件。
(function () {
  if (window.FitTimeIOS) return;
  var post = function (m) { try { window.webkit.messageHandlers.ft.postMessage(m); } catch (e) {} };
  window.FitTimeIOS = Object.freeze({
    version: 6,
    keepScreenOn: function (on) { post({ t: 'awake', on: !!on }); },                 // 训练中（没暂停）不自动锁屏
    vibrate: function (ms) { post({ t: 'vibrate', ms: Number(ms) || 0 }); },          // 震动（总毫秒数，App 按长短选强度）
    schedule: function (alerts) { post({ t: 'alerts', alerts: Array.isArray(alerts) ? alerts : [] }); }, // 后台时到点弹通知：[{ in 毫秒, title, body }]
    cancel: function () { post({ t: 'alerts', alerts: [] }); },                        // 回到前台：取消（网页自己响）
    health: function (o) { post(Object.assign({ t: 'health' }, o || {})); },   // App 2.11：Apple 健康（on / backfill / hello）
    theme: function (t, m) { post({ t: 'theme', light: t === 'light', mode: m || '' }); }, // m = 设置里选的：system 跟随系统 / light / dark              // 状态栏字的深浅
    live: function (s) { post({ t: 'live', s: s || null }); },                        // 锁屏 / 灵动岛的实时活动（null = 结束）
    widget: function (w) { post({ t: 'widget', w: w || null }); },                    // 主屏幕小组件：今天的计划
    view: function (v) { post({ t: 'view', v: String(v || '') }); },                   // 网页换到哪一页（App 1.7 原生标签栏跟着选）
    pages: function (p) { post({ t: 'pages', p: p || null }); },                      // App 1.8：原生记录、统计页的数据
    mirror: function (m) { post({ t: 'mirror', m: m || null }); },                    // App 1.8：设置页、开着的弹窗翻译成原生的行
    sound: function (wav, loud) { post({ t: 'sound', wav: String(wav || ''), loud: !!loud }); }, // 提示音（WAV 的 base64）：App 放，放时把音乐调小、放完恢复，不打断
    toast: function (s) { post({ t: 'toast', s: String(s || '') }); },                // 网页的小提示
    share: function (name, text) { post({ t: 'share', name: String(name || 'fittime.json'), text: String(text || '') }); }, // 导出文件：系统分享
    go: function (view, sec) { post({ t: 'go', v: String(view || ''), sec: String(sec || '') }); } // 换到某一页（设置里的某一项）
  });
})();
