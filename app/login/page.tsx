import { redirect } from 'next/navigation';
import Link from 'next/link';
import { authenticate, createSession, getSessionUser, audit } from '@/lib/auth';
import { LoginForm } from './LoginForm';

export const dynamic = 'force-dynamic';

/**
 * Where to land after sign-in.
 *
 * `startsWith('/')` alone is not enough: "//evil.example" starts with a slash
 * and is a protocol-relative URL, so a browser reads it as another origin and
 * leaves the site. Anything that is not a single leading slash goes home.
 */
function safeNext(next: string): string {
  return next.startsWith('/') && !next.startsWith('//') ? next : '/';
}

async function loginAction(formData: FormData) {
  'use server';
  const email = String(formData.get('email') ?? '').trim();
  const password = String(formData.get('password') ?? '');
  const next = String(formData.get('next') ?? '/');
  if (!email || !password) {
    redirect(`/login?error=missing&next=${encodeURIComponent(next)}`);
  }
  // A database hiccup is not a wrong password, and it used to be reported as
  // an unhandled error: the action threw, Next rendered its error page, and
  // the person saw a crash instead of something to act on. The pool now times
  // out instead of waiting forever (see lib/db.ts), so this path is reachable
  // rather than theoretical.
  //
  // redirect() signals by throwing, so it must stay out of the try — inside,
  // the catch would swallow its own control flow and never navigate.
  let user: Awaited<ReturnType<typeof authenticate>> = null;
  let failed = false;
  try {
    user = await authenticate(email, password);
    if (user) await createSession(user.id);
  } catch (err) {
    console.error('[login] sign-in failed:', err);
    failed = true;
  }
  if (failed) {
    redirect(`/login?error=down&next=${encodeURIComponent(next)}`);
  }
  if (!user) {
    audit(null, '/login', 'login_failed');
    redirect(`/login?error=bad&next=${encodeURIComponent(next)}`);
  }
  audit(user.id, '/login', 'login');
  redirect(safeNext(next));
}

export default async function LoginPage({ searchParams }: { searchParams: { error?: string; next?: string } }) {
  // If already signed in, bounce to next/home.
  const me = await getSessionUser();
  if (me) redirect(searchParams.next || '/');

  const errMsg =
    searchParams.error === 'bad'     ? 'Invalid email or password.' :
    searchParams.error === 'missing' ? 'Email and password are required.' :
    searchParams.error === 'down'    ? 'Could not reach the server. Wait a moment and try again.' :
    null;

  return (
    <div className="min-h-screen flex items-center justify-center bg-bg px-4">
      <div className="w-full max-w-sm">
        <div className="flex items-center gap-2 mb-8 justify-center">
          <div className="w-7 h-7 bg-brand-500 rounded-md flex items-center justify-center text-white font-bold">A</div>
          <span className="text-xl font-semibold text-ink-900">Atlas</span>
          <span className="text-ink-400">·</span>
          <span className="text-sm text-ink-500">LabStack</span>
        </div>
        <div className="rounded-2xl border border-ink-150 bg-surface shadow-card p-6">
          <h1 className="text-lg font-semibold text-ink-900 mb-1">Sign in</h1>
          <p className="text-sm text-ink-500 mb-5">Use your Atlas account to continue.</p>
          {errMsg && (
            <div className="mb-4 rounded-lg border border-danger-100 bg-danger-50/50 px-3 py-2 text-sm text-danger-500">
              {errMsg}
            </div>
          )}
          <LoginForm action={loginAction} next={safeNext(searchParams.next ?? '/')} />
        </div>
        <p className="text-[11px] text-ink-400 text-center mt-4">
          Internal tool. Accounts are provisioned by the admin.
        </p>
      </div>
    </div>
  );
}
