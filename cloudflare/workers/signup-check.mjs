// イカトドンのWebhook（account.approved。メール確認が済んだ新規登録）を受け取り、使い捨てメールのドメインならアカウントを停止する。
// メールアドレス、ドメイン、ユーザー名はログに出さない。

// 使い捨てではないと分かっているので、外部に問い合わせないドメイン
const KNOWN_DOMAINS = new Set([
  'gmail.com',
  'googlemail.com',
  'icloud.com',
  'me.com',
  'mac.com',
  'privaterelay.appleid.com',
  'outlook.com',
  'outlook.jp',
  'hotmail.com',
  'hotmail.co.jp',
  'live.com',
  'live.jp',
  'msn.com',
  'yahoo.com',
  'yahoo.co.jp',
  'ymail.ne.jp',
  'docomo.ne.jp',
  'ezweb.ne.jp',
  'au.com',
  'softbank.ne.jp',
  'i.softbank.jp',
  'ymobile.ne.jp',
  'rakumail.jp',
]);

async function verifySignature(secret, header, body) {
  const hex = /^sha256=([0-9a-f]{64})$/.exec(header ?? '')?.[1];
  if (!hex) return false;

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['verify'],
  );
  const signature = Uint8Array.from(hex.match(/../g), (byte) => parseInt(byte, 16));
  return crypto.subtle.verify('HMAC', key, signature, body);
}

async function isDisposable(domain, apiKey) {
  const response = await fetch(`https://api.usercheck.com/domain/${encodeURIComponent(domain)}`, {
    headers: { Authorization: `Bearer ${apiKey}` },
    signal: AbortSignal.timeout(5000),
  });
  // 400 は形式がおかしいドメイン。再送しても結果は変わらない
  if (response.status === 400) return false;
  if (!response.ok) throw new Error(`UserCheck ${response.status}`);

  const { disposable } = await response.json();
  if (typeof disposable !== 'boolean') throw new Error('UserCheck unexpected response');
  return disposable;
}

async function suspend(id, token) {
  const response = await fetch(`https://ika.queloud.net/api/v1/admin/accounts/${id}/action`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'suspend' }),
    signal: AbortSignal.timeout(5000),
  });
  // 404 は既に消えたアカウント
  if (!response.ok && response.status !== 404) throw new Error(`Mastodon ${response.status}`);
}

export default {
  async fetch(request, env) {
    if (request.method !== 'POST') return new Response(null, { status: 405 });

    const body = await request.arrayBuffer();
    if (!(await verifySignature(env.WEBHOOK_SECRET, request.headers.get('X-Hub-Signature'), body))) {
      return new Response(null, { status: 403 });
    }

    const { event, object } = JSON.parse(new TextDecoder().decode(body));
    if (event !== 'account.approved' || !object?.email) return new Response(null, { status: 204 });

    const { id, email } = object;
    if (!/^\d+$/.test(id)) return new Response(null, { status: 400 });

    const domain = email.slice(email.lastIndexOf('@') + 1).toLowerCase();
    if (KNOWN_DOMAINS.has(domain)) return new Response(null, { status: 204 });

    try {
      const disposable = await isDisposable(domain, env.USERCHECK_API_KEY);
      if (disposable) await suspend(id, env.MASTODON_TOKEN);
      console.log({ id, result: disposable ? 'suspended' : 'ok' });
    } catch (error) {
      // 5xx を返すと Mastodon（Sidekiq）が時間をおいて再送する
      console.error({ id, result: 'error', reason: /^(UserCheck|Mastodon) /.test(error.message) ? error.message : error.name });
      return new Response(null, { status: 503 });
    }
    return new Response(null, { status: 204 });
  },
};
