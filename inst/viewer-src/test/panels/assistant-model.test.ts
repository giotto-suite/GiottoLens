import { describe, it, expect } from 'vitest';
import {
  emptyConversation, fromState, withTurn, pending, toolLabel, parseMarkdown, parseInline,
  fromChatList, fromSavedChat, chatWhen, fromSetup, fromPrompt, pullText, showModels, emptySetup,
} from '../../panels/assistant-model.ts';

describe('conversation from R', () => {
  it('takes the whole state, defaulting what R leaves out', () => {
    const c = fromState({ available: true, busy: true, model: 'claude-opus-5-5',
      turns: [{ role: 'user', text: 'hi' }, { role: 'assistant', parts: [] } as any] });
    expect(c.available).toBe(true);
    expect(c.turns).toHaveLength(2);
    expect(fromState(null)).toEqual({ ...emptyConversation(), why: null, model: null, error: null,
      chat_id: null, save_error: null });
    expect(fromState(null).setup).toEqual(emptySetup());
  });

  it('replaces the turn being written and adds the next one, 1-based as R counts', () => {
    let c = fromState({ available: true, turns: [{ role: 'user', text: 'a' }] });
    c = withTurn(c, { index: 2, busy: true, turn: { role: 'assistant', parts: [{ type: 'text', text: 'he' }] } });
    expect(c.busy).toBe(true);
    expect(pending(c)?.parts[0]).toEqual({ type: 'text', text: 'he' });
    c = withTurn(c, { index: 2, busy: false, turn: { role: 'assistant', done: true, parts: [{ type: 'text', text: 'hello' }] } });
    expect(c.turns).toHaveLength(2);
    expect(pending(c)).toBeNull();
  });

  it('ignores a turn past the end (the next full state brings it)', () => {
    const c = fromState({ available: true, turns: [] });
    expect(withTurn(c, { index: 3, turn: { role: 'user', text: 'x' } })).toBe(c);
  });

  it('labels a tool call by its name and arguments', () => {
    expect(toolLabel({ type: 'tool', id: '1', name: 'colour_by', input: { gene: 'Cd3e' } })).toBe('colour by gene=Cd3e');
    expect(toolLabel({ type: 'tool', id: '1', name: 'select_categories',
      input: { column: 'leiden', values: ['1', '2'] } })).toBe('select categories column=leiden values=1,2');
    expect(toolLabel({ type: 'tool', id: '1', name: 'x', input: { q: 'a'.repeat(200) } })).toHaveLength(80);
  });
});

describe('markdown subset', () => {
  it('reads inline code, bold and emphasis, and leaves the rest as text', () => {
    expect(parseInline('use `color_by()` on **leiden** *now* <b>x</b>')).toEqual([
      { t: 'text', s: 'use ' }, { t: 'code', s: 'color_by()' }, { t: 'text', s: ' on ' },
      { t: 'bold', s: 'leiden' }, { t: 'text', s: ' ' }, { t: 'em', s: 'now' }, { t: 'text', s: ' <b>x</b>' },
    ]);
  });

  it('reads paragraphs, headings, lists and fenced code', () => {
    const md = '# Clusters\nThere are\nthree.\n\n- a: 10\n- b: 5\n  more about b\n1. first\n2. second\n\n```r\nviewer$zoom_to()\n```';
    const b = parseMarkdown(md);
    expect(b.map(x => x.t)).toEqual(['h', 'p', 'ul', 'ol', 'code']);
    expect(b[1]).toEqual({ t: 'p', inl: [{ t: 'text', s: 'There are three.' }] });
    expect((b[2] as any).items).toHaveLength(2);
    expect((b[2] as any).items[1].map((x: any) => x.s).join('')).toBe('b: 5 more about b');
    expect(b[4]).toEqual({ t: 'code', s: 'viewer$zoom_to()' });
  });

  it('reads a table: header, separator, rows', () => {
    const b = parseMarkdown('Top:\n\n| Cluster | Mean |\n|---|---:|\n| 3 | **5.3** |\n| 8 | 2.45 |\n\nDone.');
    expect(b.map(x => x.t)).toEqual(['p', 'table', 'p']);
    const t = b[1] as any;
    expect(t.head.map((c: any) => c[0].s)).toEqual(['Cluster', 'Mean']);
    expect(t.rows).toHaveLength(2);
    expect(t.rows[0][1]).toEqual([{ t: 'bold', s: '5.3' }]);
    // A lone `|` line without its separator stays text
    expect(parseMarkdown('a | b')[0].t).toBe('p');
  });

  it('keeps an unclosed fence as code to the end (a reply still streaming)', () => {
    expect(parseMarkdown('see:\n```\nx <- 1')).toEqual([
      { t: 'p', inl: [{ t: 'text', s: 'see:' }] }, { t: 'code', s: 'x <- 1' }]);
  });
});

describe('saved chats (adr/0052)', () => {
  it('reads the list R sends, dropping entries without an id', () => {
    const l = fromChatList({ current: 'b', chats: [
      { id: 'a', title: 'first', created: 1, updated: 2, messages: 3, model: 'claude-opus-5-5' },
      { title: 'no id' }, null, { id: 'b' }] });
    expect(l.current).toBe('b');
    expect(l.chats.map(c => c.id)).toEqual(['a', 'b']);
    expect(l.chats[1]).toEqual({ id: 'b', title: '', created: NaN, updated: NaN, messages: 0, model: null });
    expect(fromChatList(undefined)).toEqual({ current: null, chats: [] });
  });
  it('shows a saved chat as finished turns, dropping other roles', () => {
    const c = fromSavedChat({ id: 'a', title: 't', updated: 5, turns: [
      { role: 'user', text: 'hi' }, { role: 'assistant', parts: 'x' }, { role: 'system', text: 'no' }] });
    expect(c.turns).toHaveLength(2);
    expect(c.turns[1]).toMatchObject({ role: 'assistant', parts: [], done: true });
    expect(fromSavedChat(null).turns).toEqual([]);
  });
  it('says when: a time today, a date otherwise, the year when not this one', () => {
    const now = new Date(2026, 11, 10, 15, 0);
    expect(chatWhen(new Date(2026, 11, 10, 9, 30).getTime(), now)).toMatch(/9.*30|09.*30/);
    expect(chatWhen(new Date(2026, 10, 2).getTime(), now)).not.toMatch(/2026/);
    expect(chatWhen(new Date(2025, 10, 2).getTime(), now)).toMatch(/2025/);
    expect(chatWhen(NaN, now)).toBe('');
  });
});

describe('the setup (lens_assistant_setup())', () => {
  const r = {
    provider: 'claude', provider_fixed: false, providers: [{ id: 'claude', label: 'Claude' }, { id: 'gemini', label: 'Gemini' }, { id: 3 }],
    label: 'Claude', company: 'Anthropic', cli_name: 'Claude Code CLI', command: 'claude', url: 'https://claude.com/claude-code',
    option: 'GiottoLens.claude_bin', min_version: {}, new_enough: true, sign_in: 'claude auth login', signs_in: false,
    package: 'processx', package_ok: true, cli: '/opt/homebrew/bin/claude', version: '2.1.341', signed_in: true,
    auth_method: 'claude.ai', model: 'sonnet', model_fixed: false,
    models: [{ id: 'opus', label: 'Opus', about: 'most capable' }, { id: 'sonnet', label: 'Sonnet', about: 'faster' }],
    accepted: false, notice: ['It sends your data to Anthropic.', 'More.'], ready: false,
  };

  it('reads what R says, with NULLs and an unknown sign-in as null', () => {
    const s = fromSetup(r);
    expect(s.cli).toBe('/opt/homebrew/bin/claude');
    expect(s.models.map(m => m.id)).toEqual(['opus', 'sonnet']);
    expect(s.notice).toHaveLength(2);
    expect(s.providers.map(p => p.id)).toEqual(['claude', 'gemini']);
    // The models: once signed in, or when Claude Code cannot say
    const m = { ...s, cli: '/x', new_enough: true };
    expect([true, false, null].map(signed_in => showModels({ ...m, signs_in: true, signed_in }, false))).toEqual([true, false, false]);
    expect([true, false, null].map(signed_in => showModels({ ...m, signs_in: false, signed_in }, false))).toEqual([true, false, true]);
    expect(showModels({ ...m, signs_in: false, signed_in: null }, true)).toBe(false);
    expect(fromPrompt({ provider: 'chatgpt', url: 'https://auth.openai.com/x', code: 'AB-1', paste: false }))
      .toEqual({ provider: 'chatgpt', url: 'https://auth.openai.com/x', code: 'AB-1', paste: false });
    expect(fromPrompt({ provider: 'gemini', url: 'javascript:alert(1)', paste: true })).toBeNull();
    expect(s.min_version).toBeNull();
    expect(s.account).toBeNull();
    expect(s.pull).toBeNull();
    const pull = fromSetup({ ...r, pull: { model: 'm', completed: 1.2e9, total: 3.3e9 } }).pull!;
    expect(pullText(pull)).toBe('1.2 of 3.3 GB');
    expect(pullText({ ...pull, total: 0 })).toBe('starting…');
    expect(fromSetup({ ...r, account: 'someone@example.org' }).account).toBe('someone@example.org');
    // Only a web address becomes a link
    expect(fromSetup({ ...r, url: 'javascript:alert(1)' }).url).toBe('');
    // jsonlite sends NULL as {} and NA as null
    const t = fromSetup({ ...r, cli: {}, version: {}, signed_in: null, auth_method: null, notice: 'one' });
    expect(t.cli).toBeNull();
    expect(t.signed_in).toBeNull();
    expect(t.notice).toEqual(['one']);
    expect(fromSetup(undefined)).toEqual(emptySetup());
    // A model entry without an id is dropped
    expect(fromSetup({ ...r, models: [{ label: 'x' }, r.models[0]] }).models).toHaveLength(1);
  });
});
