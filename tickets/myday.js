/* My day: the personal home page. One database call (my_day) fills the whole screen; ticking an action item is the
   only thing that writes. The database decides what "mine" means and what this person may see. */

state.myday = null;          // { data, at }
state.mydayDone = false;     // "Show done" in My action items

const MD_ITEMS_ALL = '#/meetings?tab=items&items=open&mine=1&days=0&show=list';
const MD_PILL = { overdue: ['Overdue', 'pb-urgent'], high: ['High', 'pb-high'], item: ['Action item', 'pb-item'] };
const mdDay = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', month: 'short', day: 'numeric' });
const mdDate = ts => ts ? mdDay.format(new Date(ts)) : '';
const mdPlainDate = d => d ? new Date(d + 'T12:00:00Z').toLocaleDateString('en-US', { timeZone: 'UTC', month: 'short', day: 'numeric' }) : '';   // a date with no time
const mdSubject = s => Charts.esc(s || '(no subject)');

/** Something changed: fetch again next time (at once if My day is showing). The old numbers stay up until then. */
function invalidateMyDay() { if (state.myday) state.myday.at = 0; if (state.route === 'myday') renderMyDay(); }
function repaintMyDay() { Charts.countUp.skip = true; try { paintMyDay(); } finally { Charts.countUp.skip = false; } }   // no count-up animation

function mydaySkeleton() {
  const k = () => `<div class="kpi" style="pointer-events:none"><div class="kpi-top">${sk(36, 36)}${sk(110, 12)}</div>${sk(70, 30)}${sk(130, 10)}</div>`;
  const c = () => `<div class="card w6" style="pointer-events:none">${sk(150, 14)}<div style="margin-top:14px">${sk(300, 90)}</div></div>`;
  return `<div class="hello"><div>${sk(320, 30)}</div></div><div class="kpis">${Array.from({ length: 4 }, k).join('')}</div><div class="dgrid">${c()}${c()}</div>`;
}

async function renderMyDay() {
  const el = $('viewMyday'), uid = state.uid;
  if (state.myday) {
    repaintMyDay();
    if (Date.now() - state.myday.at < 60000) return;
  } else el.innerHTML = mydaySkeleton();
  const { data, error } = await sb.rpc('my_day');
  if (state.uid !== uid) return;                       // someone else signed in meanwhile
  if (error || !data) {
    if (!state.myday) el.innerHTML = `<div class="card w12"><h3>Couldn't load your day</h3><p class="hint">${Charts.esc(error ? error.message : 'No data')}</p><button type="button" data-md-retry>Try again</button></div>`;
    return;
  }
  state.myday = { data, at: Date.now() };
  if (state.route === 'myday') paintMyDay();
}

function paintMyDay() {
  const d = state.myday.data, c = d.counts, now = new Date();
  const hour = Number(new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', hour: 'numeric', hour12: false }).format(now));
  const first = ((state.staff && state.staff.full_name) || '').trim().split(/\s+/)[0];
  const dateText = now.toLocaleDateString('en-US', { timeZone: 'America/New_York', weekday: 'long', month: 'long', day: 'numeric' });
  const none = text => `<p class="md-empty">${text}</p>`;
  const more = (href, text) => `<a class="more" href="${href}">${text} →</a>`;

  const kpis = [
    Charts.kpi({ href: ticketsHref({ view: 'myopen' }), label: 'My open tickets', value: c.mine, icon: 'inbox', tone: 'accent', sub: 'assigned to me' }),
    Charts.kpi({ href: ticketsHref({ view: 'due' }), label: 'Due or overdue', value: c.due, icon: 'clock', tone: c.due ? 'bad' : 'muted', sub: c.due ? 'due today or earlier' : 'nothing due today' }),
    Charts.kpi({ href: MD_ITEMS_ALL, label: 'My action items', value: c.items, icon: 'checks', tone: 'brass', sub: 'open, from meetings' }),
    Charts.kpi({ href: ticketsHref({ view: 'watchopen' }), label: 'Watching', value: c.watching, icon: 'eye', tone: 'good', sub: 'open, assigned to others' }),
  ].join('');

  const attention = (d.attention || []).map(a => {
    const [label, tone] = MD_PILL[a.type];
    const pill = `<span class="badge ${tone}">${label}</span>`;
    if (a.type !== 'item') {
      return `<a href="#${a.n}">${pill}<span class="t"><b>${mdSubject(a.subject)}</b><span>#${a.n}</span></span><span class="age">${a.type === 'overdue' ? 'due ' + mdDate(a.when) : 'updated ' + mdDate(a.when)}</span></a>`;
    }
    const target = a.attended ? `href="#" data-md-meeting="${Charts.esc(a.key)}"` : `href="${MD_ITEMS_ALL}"`;
    return `<a ${target}>${pill}<span class="t"><b>${mdSubject(a.subject)}</b><span>${Charts.esc(a.title)}</span></span><span class="age">due ${mdPlainDate(a.due_date)}</span></a>`;
  }).join('');

  const ticketRow = (t, sub) => `<a href="#${t.n}"><span class="t"><b>${mdSubject(t.subject)}</b><span>#${t.n} · ${sub}</span></span><span class="badge st-${Charts.esc(t.status)}">${Charts.esc(t.status)}</span></a>`;
  const myTickets = d.tickets.length
    ? `<div class="attn two">${d.tickets.map(t => ticketRow(t, 'updated ' + mdDate(t.updated_on))).join('')}</div>${more(ticketsHref({ view: 'myopen' }), `View all ${Charts.nf(c.mine)}`)}`
    : none('No open tickets');

  const itemRowHtml = i => {
    const done = i.resolved;
    const title = i.attended ? `<a href="#" data-md-meeting="${Charts.esc(i.meeting_key)}">${Charts.esc(i.title)}</a>` : Charts.esc(i.title);
    return `<div class="mditem ${done ? 'done' : ''}">
      <button type="button" class="tick ${done ? 'on' : ''}" data-md-tick="${Charts.esc(i.meeting_key)}" data-idx="${i.idx}" aria-pressed="${done}" aria-label="${done ? 'Re-open this item' : 'Mark this item done'}" title="${done ? 'Re-open' : 'Mark done'}">${Charts.icon('check', 14)}</button>
      <div><div class="task">${Charts.esc(i.task)}</div>
        <div class="sub">${title} · ${mdDate(i.ended_at)}${i.owner && !i.owner_is_me ? ' · via ' + Charts.esc(i.owner) : ''}${i.attended ? '' : ' <span class="chip" title="You were not in this meeting, so only this line is shown to you.">Not attended</span>'}</div></div></div>`;
  };
  const openItems = d.items_open.length ? d.items_open.map(itemRowHtml).join('') : none('No open action items');
  const doneItems = state.mydayDone ? (d.items_done.length ? d.items_done.map(itemRowHtml).join('') : none('Nothing marked done yet')) : '';
  const itemsFoot = `<div class="md-foot">${c.items > d.items_open.length ? more(MD_ITEMS_ALL, `View all ${Charts.nf(c.items)}`) : '<span></span>'}
    <button type="button" class="mini" data-md-done aria-pressed="${state.mydayDone}">${state.mydayDone ? 'Hide done' : `Show done${d.done_total ? ` (${Charts.nf(d.done_total)})` : ''}`}</button></div>`;

  const watching = d.watching.length
    ? `<div class="attn two">${d.watching.map(t => ticketRow(t, Charts.esc(t.assignee || (t.assigned_to ? t.assigned_to.split('@')[0] : 'Unassigned')))).join('')}</div>${more(ticketsHref({ view: 'watchopen' }), `View all ${Charts.nf(c.watching)}`)}`
    : none("You aren't watching anyone else's open tickets");
  const meetingsList = d.meetings.length
    ? `<div class="attn two">${d.meetings.map(m => `<a href="#" data-md-meeting="${Charts.esc(m.key)}"><span class="t"><b>${Charts.esc(m.title)}</b></span><span class="age">${mdDate(m.ended_at)}</span></a>`).join('')}</div>${more('#/meetings', 'All meetings')}`
    : none('No meeting notes yet');

  const team = d.team ? `<div class="card w6 md-team"><h3>Team overview</h3><p class="hint">Open tickets per person, top 8</p>${Charts.hbars({
    empty: 'No open tickets',
    items: d.team.map((p, i) => ({ label: p.email ? (p.name || p.email.split('@')[0]) : 'Unassigned', n: p.n, color: p.email ? CAT_COLORS[i % CAT_COLORS.length] : 'var(--warn)',
      href: p.email ? ticketsHref({ view: 'active', assignee: p.email }) : ticketsHref({ view: 'unassigned' }) })),
  })}</div>` : '';

  $('viewMyday').innerHTML = `
    <div class="hello"><div><h1>${hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'}${first ? ', ' + Charts.esc(first) : ''} <span class="md-date"><span class="md-dot">· </span>${Charts.esc(dateText)}</span></h1></div>
      <button type="button" class="primary" data-md-new>+ New ticket</button></div>
    <div class="kpis md-kpis">${kpis}</div>
    <div class="dgrid">
      ${attention ? `<div class="card w12 md-attention"><h3>Needs attention</h3><div class="attn">${attention}</div></div>` : ''}
      <div class="card w6 md-tickets"><h3>My tickets</h3>${myTickets}</div>
      <div class="card w6 md-items"><h3>My action items</h3>${openItems}${doneItems}${itemsFoot}</div>
      <div class="card w6 md-watching"><h3>Watching</h3>${watching}</div>
      <div class="card w6 md-meetings"><h3>Recent meetings</h3>${meetingsList}</div>
      ${team}
    </div>
    <p class="md-end">Everything else is in <a href="#/dashboard">All tickets</a></p>`;
  Charts.countUp($('viewMyday'));
}

/** Tick or re-open an action item: the screen changes first, then it is saved (and put back if saving fails). */
async function mdSetItem(key, idx, resolved, quiet) {
  if (!state.myday) return;
  const d = state.myday.data, same = i => i.meeting_key === key && i.idx === idx;
  const item = d.items_open.find(same) || d.items_done.find(same);
  if (!item || item.resolved === resolved) return;
  const before = JSON.stringify(d);
  d.items_open = d.items_open.filter(i => !same(i)); d.items_done = d.items_done.filter(i => !same(i));
  item.resolved = resolved;
  (resolved ? d.items_done : d.items_open).unshift(item);
  d.counts.items += resolved ? -1 : 1; d.done_total += resolved ? 1 : -1;
  d.attention = (d.attention || []).filter(a => !(resolved && a.type === 'item' && a.key === key && a.idx === idx));
  repaintMyDay();

  const { error } = item.attended
    ? await sb.rpc('set_meeting_item', { p_key: key, p_kind: 'action', p_idx: idx, p_resolved: resolved })
    : await sb.rpc('set_meeting_item_about_me', { p_key: key, p_idx: idx, p_resolved: resolved });
  if (error) { state.myday = { data: JSON.parse(before), at: Date.now() }; paintMyDay(); toast("Couldn't save that: " + error.message); return; }
  if (typeof itemStatus !== 'undefined') itemStatus.set(itemKey(key, 'action', idx), { resolved, by: state.email, at: new Date().toISOString() });   // keep the Meetings tab in step
  if (!quiet) toast(resolved ? 'Marked done' : 'Re-opened', () => mdSetItem(key, idx, !resolved, true));
  const fresh = await sb.rpc('my_day');          // the next open item moves up into the list
  if (!fresh.error && fresh.data) { state.myday = { data: fresh.data, at: Date.now() }; if (state.route === 'myday') repaintMyDay(); }
}

$('viewMyday').addEventListener('click', async e => {
  const tick = e.target.closest('[data-md-tick]');
  if (tick) { mdSetItem(tick.dataset.mdTick, Number(tick.dataset.idx), tick.getAttribute('aria-pressed') !== 'true'); return; }
  if (e.target.closest('[data-md-done]')) { state.mydayDone = !state.mydayDone; repaintMyDay(); return; }
  if (e.target.closest('[data-md-new]')) { openNewTicket(); return; }
  if (e.target.closest('[data-md-retry]')) { state.myday = null; renderMyDay(); return; }
  const meeting = e.target.closest('[data-md-meeting]');
  if (meeting) {
    e.preventDefault();
    await ensureMeetings();
    openMeeting(meeting.dataset.mdMeeting);
  }
});
