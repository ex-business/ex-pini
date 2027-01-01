'use strict';
import {t} from './appearance.js';

const $ = id => document.getElementById(id);
const HOME = 0, CHAT = 1, RECEIPTS = 2, DEVICES = 3;
const SEND_SCOPE = 2, RUNNING = 1;
const ACCEPTED = 1, DECLINED = 3, UNKNOWN = 4;

function label(zh, en) {
  const translated = t(zh);
  return translated === zh && document.documentElement.lang.startsWith('en') ? en : translated;
}

function text(node, value) {
  if (node.textContent !== value) node.textContent = value;
}

function receiptState(state) {
  if (state === ACCEPTED) return label('已接收', 'Received');
  if (state === DECLINED) return label('已拒绝', 'Declined');
  return label('回执未知，待核对', 'Unknown · Check receipt');
}

function receiptTime(at) {
  const date = new Date(at * 1000);
  if (!at || !Number.isFinite(date.getTime())) return '';
  return date.toLocaleString(document.documentElement.lang.startsWith('en') ? 'en' : 'zh-CN', {
    month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit'
  });
}

// 共享会话具有发送范围仍需桌面交接控制权，不能仅凭配对范围显示可发送。
function sessionRole(device) {
  if (device.scope !== SEND_SCOPE) return t('只读访问');
  if (device.sharing && device.sharing.canSend !== 1) return label('共享观看', 'Viewing only');
  if (device.running === RUNNING) return t('桌面正在运行');
  return device.online && device.canSend ? label('可发送消息', 'Can send') : label('暂不可发送', 'Cannot send now');
}

// 回执只说明送达情况。主机请求和对端交接分开显示，不从聊天内容推断来源或执行结果。
function receiptRow(item, platform) {
  const row = document.createElement('div');
  row.className = 'receipt-row';
  row.dataset.state = item.state;
  const title = document.createElement('b'), time = document.createElement('time');
  title.textContent = [platform, receiptState(item.state)].filter(Boolean).join(' · ');
  time.textContent = receiptTime(item.at);
  row.append(title, time);
  for (const [name, value] of [[label('请求', 'Request'), item.id], [label('运行', 'Run'), item.run]]) {
    if (!value) continue;
    const detail = document.createElement('small');
    detail.textContent = name + ' · ' + value;
    row.append(detail);
  }
  return row;
}

function deviceCard(id, device) {
  const card = $(id), secondary = id === 'peer';
  const role = secondary ? label('第二台电脑', 'Second computer') : label('主电脑', 'Main computer');
  const online = !!device?.online;
  const status = !device ? label('未连接', 'Not connected') : online ? label('在线', 'Online') : label('离线', 'Offline');
  let detail = label('接收邀请', 'Open invitation');
  if (device) {
    if (!online) detail = label('连接中断', 'Disconnected');
    else if (device.running === RUNNING) detail = label('运行中', 'Running');
    else if (device.canSend) detail = label('可发送消息', 'Can send');
    else if (!secondary && device.scope !== SEND_SCOPE) detail = t('只读访问');
    else detail = label('暂不可发送', 'Cannot send now');
  }
  card.classList.toggle('offline', !online);
  text(card.querySelector('.presence'), status);
  text(card.querySelector('b'), device?.platform || role);
  text(card.querySelector('small'), device?.platform ? role + ' · ' + detail : detail);
  const art = device?.platform === 'Mac' || (!device?.platform && !secondary) ? '#laptop' : '#workstation';
  const graphic = card.querySelector('.computer use');
  if (graphic.getAttribute('href') !== art) graphic.setAttribute('href', art);
}

export function setupPanel({command, peer, disconnectPeer, handoff, check, status}) {
  const pages = ['home', 'chat-page', 'receipts', 'devices'].map($);
  const tabs = [...document.querySelectorAll('nav button')];
  const staticLabels = [...document.querySelectorAll('[data-en]')].map(node => [node, node.textContent]);
  const root = document.documentElement;
  let data = null, page = HOME, chatPosition = null, receiptKey = '';

  function heading() {
    const devices = page === DEVICES;
    $('mascot').hidden = devices;
    text($('headline'), devices ? label('我的设备', 'My devices') : label('指挥台', 'Command center'));
    const online = Number(!!data.online) + Number(!!data.peer?.online);
    text($('summary'), devices ? label('每台电脑仅共享已授权会话。', 'Each computer shares only its authorized chat.')
      : online + label(' 台在线', ' online') + '  ·  ' + sessionRole(data));
  }

  function open(next) {
    if (!data || !Number.isInteger(next) || !pages[next]) return;
    if (page === next && document.body.dataset.page === String(next)) return;
    // 保持原消息节点和窗口滚动方式。离开时若在追踪最新消息，回来仍追踪最新。
    if (page === CHAT) {
      chatPosition = window.scrollY + window.innerHeight >= root.scrollHeight - 100 ? null : window.scrollY;
    }
    page = next;
    document.body.dataset.page = page;
    $('machines').hidden = page !== HOME && page !== DEVICES;
    $('editor').hidden = page !== CHAT;
    pages.forEach((node, index) => { node.hidden = index !== page; });
    tabs.forEach((tab, index) => {
      if (index === page) tab.setAttribute('aria-current', 'page');
      else tab.removeAttribute('aria-current');
    });
    heading();
    window.scrollTo(0, page === CHAT ? (chatPosition ?? root.scrollHeight) : 0);
  }

  function receipts() {
    const rows = data.receipts || [], remote = data.peer;
    const checking=!!data.pendingId;
    text($('check').querySelector('span'), checking ? label('核对原指令', 'Check command') : label('刷新回执', 'Refresh'));
    $('check').disabled = !data.online || data.checking || refreshing;
    const key = JSON.stringify([root.lang, data.platform, rows, remote?.platform, remote?.receipt,data.awaiting]);
    if (receiptKey === key) return;
    receiptKey = key;
    // 本地未决项没有桌面时间，优先暴露待核对风险，不用旧成功遮住新指令。
    const rank = row => !row.at && row.state === UNKNOWN ? Number.MAX_SAFE_INTEGER : row.at;
    const sorted = [...rows].sort((a, b) => rank(b) - rank(a));
    const latest = sorted[0];
    const count = rows.filter(item => item.state === UNKNOWN).length + Number(!!data.awaiting || remote?.receipt === UNKNOWN);
    $('peer-check').hidden = !data.awaiting;
    text($('peer-check'), data.awaiting ? label('核对交接', 'Check handoff')+' · '+data.awaiting : '');
    $('unknown').hidden = count === 0;
    text($('unknown'), String(count));
    const empty = label('暂无指令回执', 'No receipts yet');
    $('last-receipt').dataset.state = latest?.state || 0;
    text($('receipt-state'), latest ? receiptState(latest.state) : empty);
    text($('receipt-info'), latest ? [data.platform, receiptTime(latest.at)].filter(Boolean).join(' · ')
      : label('发送指令后在这里查看', 'Send a command to see its receipt here'));
    $('receipt-list').replaceChildren(...(latest ? sorted.map(item => receiptRow(item, data.platform)) : [empty]));
    $('peer-receipt').hidden = !remote?.receipt;
    text($('peer-receipt'), remote?.receipt ?
      [label('最近交接', 'Latest handoff'), remote.platform, receiptState(remote.receipt)].join(' · ') : '');
  }

  let refreshing=false;
  function details(visible) {
    const expanded=!!(visible && data?.peer);
    $('peer-session').setAttribute('aria-expanded',String(expanded));
    $('peer-detail').hidden=!expanded;
    text($('peer-address'),expanded ? data.peer.platform+' · '+data.peerOrigin : '');
  }

  function devices() {
    const other=data.peer;
    const available=data.canSend && other?.canSend && other.online && !data.awaiting;
    const reason=data.awaiting ? label('请先在回执页核对上一条交接', 'Check the previous handoff in Receipts first.')
      : data.browsing ? label('回到最新消息后可交接', 'Return to the latest messages to hand off.')
      : label('两端都需要空闲且有发送权限', 'Both computers must be idle with send access.');
    text($('peer-session').querySelector('b'), other?.platform || label('第二台电脑', 'Second computer'));
    text($('peer-session').querySelector('small'), other ? label('查看连接详情', 'Connection details') : label('使用另一台电脑的邀请连接', 'Connect with a desktop invitation'));
    $('invite').hidden = !!other;
    if(!other || !$('peer-detail').hidden)details(!!other);
    $('handoff-hint').hidden = !other || available;
    text($('handoff-hint'),other && !available ? reason : '');
    for(const button of document.querySelectorAll('.handoff')){
      button.hidden=!other;
      button.disabled=!available;
    }
  }

  function update(value) {
    if (!value?.connected) return reset();
    const first = !data;
    data = value;
    if (first) {
      $('pairing').hidden = true;
      for (const id of ['conversation', 'composer', 'disconnect', 'dock']) $(id).hidden = false;
      open(HOME);
    }
    heading();
    deviceCard('host', data);
    deviceCard('peer', data.peer);
    const canCompose = data.online && data.canSend && data.scope === SEND_SCOPE && data.running !== RUNNING;
    text($('command').querySelector('span'), canCompose ? label('下达指令', 'Give a command') : label('查看会话', 'View chat'));
    $('command').classList.toggle('view-only', !canCompose);
    const title = data.title || t('移动会话');
    text($('chat-name'), title);
    // 阅读历史时客户端暂停实时摘要，纯附件消息也可能没有正文。
    text($('chat-preview'), data.latest || ($('messages').childElementCount ?
      label('打开会话查看消息', 'Open chat to view messages') : t('还没有消息')));
    text($('host-session'), title);
    text($('host-scope'), [data.platform, sessionRole(data)].filter(Boolean).join(' · '));
    devices();
    receipts();
  }

  // 重新配对或撤权时移除上一个授权会话的摘要和请求编号；原会话草稿仍由客户端管理。
  function reset() {
    data = null;
    details(false);
    text($('handoff-hint'),'');
    page = HOME;
    chatPosition = null;
    receiptKey = '';
    delete document.body.dataset.page;
    $('pairing').hidden = false;
    for (const node of [...pages, $('machines'), $('editor'), $('dock'), $('conversation'), $('composer'), $('disconnect')]) node.hidden = true;
    for (const id of ['summary', 'chat-name', 'chat-preview', 'receipt-state', 'receipt-info', 'receipt-list', 'peer-receipt', 'peer-check', 'host-session', 'host-scope', 'unknown']) $(id).replaceChildren();
    for (const node of document.querySelectorAll('.device b, .device small, .presence, #peer-session b, #peer-session small')) node.replaceChildren();
    window.scrollTo(0, 0);
  }

  // 外观包可能在配对前加载，或在增量同步期间切换。保留原本的颜色变量与翻译优先级。
  const systemDark = matchMedia('(prefers-color-scheme: dark)');
  let appearance = '';
  function syncLabels() {
    const background = root.style.getPropertyValue('--background').trim();
    const key = [root.lang, background, systemDark.matches].join('|');
    if (appearance === key) return;
    appearance = key;
    const rgb = /^#[a-f0-9]{6}$/i.test(background) ? background.slice(1).match(/../g).map(c => parseInt(c, 16)) : null;
    const dark = rgb ? 0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2] < 128 : systemDark.matches;
    root.classList.toggle('dark', dark);
    for (const [node, zh] of staticLabels) text(node, label(zh, node.dataset.en));
    if (data) update(data);
  }
  new MutationObserver(syncLabels).observe(root, {attributes:true, attributeFilter:['lang', 'style']});
  systemDark.addEventListener('change', syncLabels);
  syncLabels();

  for (const button of document.querySelectorAll('[data-open]')) button.onclick = () => open(Number(button.dataset.open));
  $('host').onclick = () => open(page === HOME ? DEVICES : CHAT);
  $('command').onclick = () => {
    if (!data) return;
    open(CHAT);
    if (data.online && data.canSend && data.scope === SEND_SCOPE && data.running !== RUNNING) command();
  };
  $('invite').onclick = () => peer();
  function showPeer(toggle) {
    if(!data?.peer)return peer();
    const expand=!toggle || $('peer-detail').hidden;
    open(DEVICES);
    details(expand);
    if(expand)$('peer-detail').scrollIntoView({block:'nearest'});
  }
  $('peer').onclick = () => showPeer(false);
  $('peer-session').onclick = () => showPeer(true);
  $('unlink').onclick = () => disconnectPeer();
  for (const button of document.querySelectorAll('.handoff')) button.onclick = () => handoff();
  $('peer-check').onclick = () => handoff();
  $('check').onclick = async () => {
    refreshing=true;receipts();
    try { await check(); }
    catch (error) { if (data) status(error.message || t('请求未成功')); }
    finally { refreshing=false;if(data)receipts(); }
  };
  function latest() {
    chatPosition=null;
    if(page===CHAT)window.scrollTo(0,root.scrollHeight);
  }
  return {update, open, reset, latest};
}
