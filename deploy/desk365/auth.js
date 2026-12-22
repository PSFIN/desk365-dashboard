/* desk365.choosegulfcoast.com: Microsoft sign-in + ticket data, the same way as tickets.choosegulfcoast.com.
   Sign-in is Supabase's "azure" provider (company tenant). The tickets come from the `gulfcoast-tickets` database
   (the 10-minute copy of Desk365), so its row-level security decides who sees what: active staff only, and
   HR / onboarding tickets for admins only. There is no Desk365 key or Desk365 feed behind this page.
   The key below is Supabase's PUBLIC key; on its own it can read nothing. */
(function () {
  'use strict';
  const SUPABASE_URL = 'https://sfxaaxdkfmddisnntcty.supabase.co';
  const SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InNmeGFheGRrZm1kZGlzbm50Y3R5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ1ODc0NjYsImV4cCI6MjExMDE2MzQ2Nn0.SsjahDDBQFHJ9Ek8pRLPfutoi0mZmj5Tkyxr-DDvjOs';
  const sb = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { flowType: 'pkce' } });

  /* ---------- the sign-in screen (covers the dashboard until the person is confirmed as staff) ---------- */
  const style = document.createElement('style');      // in <head>, so the Sign out button keeps its look
  style.textContent = `
      #gcGate { position: fixed; inset: 0; z-index: 100000; display: flex; align-items: center; justify-content: center; background: linear-gradient(135deg, #003158, #2e6da4); font-family: Inter, system-ui, sans-serif; padding: 20px; }
      #gcGate .box { background: #fff; color: #1a1a2e; border-radius: 16px; padding: 34px 32px; width: 100%; max-width: 380px; text-align: center; box-shadow: 0 20px 60px rgba(0,0,0,.35); }
      #gcGate h2 { font-size: 20px; margin: 0 0 8px; }
      #gcGate p { font-size: 13.5px; line-height: 1.5; color: #5b6475; margin: 0 0 20px; }
      #gcGate button { display: inline-flex; align-items: center; gap: 10px; border: 1px solid #c9d1de; background: #fff; color: #1a1a2e; font: 600 14px Inter, system-ui, sans-serif; border-radius: 8px; padding: 11px 18px; cursor: pointer; }
      #gcGate button:hover { background: #f3f6fb; }
      #gcGate .err { color: #b42318; margin: 14px 0 0; }
      #gcGate [hidden] { display: none; }
      #gcSignOut { background: rgba(255,255,255,.14); color: #fff; border: 1px solid rgba(255,255,255,.35); border-radius: 6px; padding: 7px 12px; font-size: 12px; font-weight: 600; cursor: pointer; }`;
  document.head.appendChild(style);
  const gate = document.createElement('div');
  gate.id = 'gcGate';
  gate.innerHTML = `
    <div class="box">
      <h2>Support Dashboard</h2>
      <p id="gcText">Checking your sign-in…</p>
      <button type="button" id="gcSignIn" hidden>
        <svg width="18" height="18" viewBox="0 0 21 21" aria-hidden="true"><path fill="#f25022" d="M1 1h9v9H1z"/><path fill="#7fba00" d="M11 1h9v9h-9z"/><path fill="#00a4ef" d="M1 11h9v9H1z"/><path fill="#ffb900" d="M11 11h9v9h-9z"/></svg>
        <span>Sign in with Microsoft</span>
      </button>
      <button type="button" id="gcOther" hidden>Sign out</button>
      <p class="err" id="gcError" hidden></p>
    </div>`;
  document.body.appendChild(gate);
  const el = id => document.getElementById(id);
  const say = text => { el('gcText').textContent = text; };
  const fail = text => { el('gcError').textContent = text; el('gcError').hidden = !text; };

  el('gcSignIn').addEventListener('click', async () => {
    el('gcSignIn').disabled = true; fail('');
    const { error } = await sb.auth.signInWithOAuth({ provider: 'azure', options: { scopes: 'email', redirectTo: location.origin + location.pathname } });
    if (error) { el('gcSignIn').disabled = false; fail("Microsoft sign-in isn't available right now. " + error.message); }
  });
  el('gcOther').addEventListener('click', () => sb.auth.signOut());

  // Back from Microsoft with a problem (declined, wrong account, ...): say so.
  const returned = new URLSearchParams(location.search).get('error_description') || new URLSearchParams(location.hash.slice(1)).get('error_description');
  if (returned) history.replaceState(null, '', location.pathname);

  let signedInAs = null;
  const ready = (async () => {
    const { data: { session } } = await sb.auth.getSession();
    if (!session) {
      say('Use your Gulf Coast Microsoft account.');
      el('gcSignIn').hidden = false;
      if (returned) fail(returned.replace(/\+/g, ' '));
      return false;
    }
    const email = (session.user.email || '').toLowerCase();
    const { data: me, error } = await sb.from('staff').select('email,full_name,is_admin,active').eq('email', email).maybeSingle();
    if (error || !me || me.active === false) {
      say(error ? "Couldn't check the staff list. Reload to try again." : `${email} isn't on the staff list. Ask an admin to add you.`);
      el('gcOther').hidden = false;
      return false;
    }
    signedInAs = me;
    gate.remove();
    const bar = document.querySelector('.header-right');
    if (bar) {
      const out = document.createElement('button');
      out.type = 'button'; out.id = 'gcSignOut'; out.textContent = 'Sign out'; out.title = me.email;
      out.addEventListener('click', () => sb.auth.signOut());
      bar.appendChild(out);
    }
    return true;
  })().catch(err => { say("Couldn't check your sign-in. Reload to try again."); fail(err.message || String(err)); return false; });

  // Signing out (here or in another tab) reloads, so no ticket data stays on the screen.
  sb.auth.onAuthStateChange(event => { if (event === 'SIGNED_OUT') location.reload(); });

  /* ---------- data: answers the same requests the page used to send to Desk365 ---------- */
  // Ticket text is written into the page as HTML in places, so characters that could become markup or script are
  // swapped for look-alikes before the page ever sees them.
  const clean = v => typeof v !== 'string' ? v : v
    .replace(/</g, '‹').replace(/>/g, '›').replace(/"/g, '”').replace(/'/g, '’').replace(/`/g, '‘').replace(/\\/g, '⧵')
    .replace(/&(?=#|[a-z]+;)/gi, '＆');
  const cleanTicket = t => Object.fromEntries(Object.entries(t || {}).map(([k, v]) => [k, clean(v)]));

  async function fetchTickets(path) {
    const u = new URL(path, location.origin);
    if (u.pathname === '/tickets/details') {
      const { data, error } = await sb.from('desk365_tickets').select('raw').eq('ticket_number', Number(u.searchParams.get('ticket_number'))).maybeSingle();
      if (error) throw new Error(error.message);
      if (!data) throw new Error('Ticket not found');
      return { ticket: cleanTicket(data.raw) };
    }
    if (u.pathname !== '/tickets') throw new Error('Unknown request');
    const size = Number(u.searchParams.get('ticket_count')) || 30, from = Number(u.searchParams.get('offset')) || 0;
    const filters = JSON.parse(u.searchParams.get('filters') || '{}');
    let q = sb.from('desk365_tickets').select('raw', { count: 'exact' });
    if (filters.status) q = q.in('status', filters.status);
    const { data, count, error } = await q.order('ticket_number', { ascending: false }).range(from, from + size - 1);
    if (error && error.code === 'PGRST103') return { count: from, tickets: [] };   // asked past the last ticket
    if (error) throw new Error(error.message);
    return { count, tickets: data.map(r => cleanTicket(r.raw)) };
  }

  // How current the copy is: the newest ticket change in it (Desk365 times are UTC).
  async function dataAsOf() {
    const { data } = await sb.from('desk365_tickets').select('updated_on').not('updated_on', 'is', null).order('updated_on', { ascending: false }).limit(1);
    if (!data || !data.length) return 'unknown';
    return new Date(data[0].updated_on.replace(' ', 'T') + 'Z').toLocaleString('en-US', { month: 'short', day: 'numeric', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZoneName: 'short' });
  }

  window.GC = {
    start: fn => ready.then(ok => { if (ok) return fn(); }),
    fetch: fetchTickets,
    dataAsOf,
    me: () => signedInAs,
  };
})();
