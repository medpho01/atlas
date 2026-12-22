'use client';

import { useFormStatus } from 'react-dom';
import { Loader2 } from 'lucide-react';

/**
 * The sign-in form, as a client component purely so it can show that it is
 * working.
 *
 * The server action behind it is not instant and cannot be: it runs a bcrypt
 * comparison at cost 12, writes a session row, and then renders whatever page
 * the redirect lands on — and the default landing page is the Overview, which
 * is force-dynamic and fans out into nine parallel queries over the analytics
 * views. A second or three is normal and a slow moment is longer.
 *
 * Before this, none of that was visible. The button stayed enabled, nothing
 * moved, and the page looked frozen — so the natural response was to click
 * Sign in again, which posted the whole thing a second time and raced the
 * first. useFormStatus is what the submitting state is for; the fieldset goes
 * with it so the fields cannot be edited mid-flight either.
 */
function SubmitButton() {
  const { pending } = useFormStatus();
  return (
    <button
      type="submit"
      disabled={pending}
      aria-busy={pending}
      className="w-full h-10 bg-brand-600 text-white rounded-lg text-sm font-semibold
                 hover:bg-brand-700 transition mt-2 inline-flex items-center justify-center gap-2
                 disabled:opacity-70 disabled:cursor-not-allowed"
    >
      {pending && <Loader2 className="w-4 h-4 animate-spin" aria-hidden />}
      {pending ? 'Signing in…' : 'Sign in'}
    </button>
  );
}

export function LoginForm({
  action,
  next,
}: {
  action: (formData: FormData) => Promise<void>;
  next: string;
}) {
  return (
    <form action={action} className="space-y-3">
      <FormFields next={next} />
    </form>
  );
}

/** Split out so useFormStatus sits inside the <form> it is reporting on. */
function FormFields({ next }: { next: string }) {
  const { pending } = useFormStatus();
  return (
    <fieldset disabled={pending} className="space-y-3 border-0 p-0 m-0">
      <input type="hidden" name="next" value={next} />
      <label className="block">
        <span className="text-[11px] uppercase tracking-wider text-ink-500 font-semibold">Email</span>
        <input
          name="email"
          type="email"
          autoComplete="email"
          required
          autoFocus
          className="mt-1 w-full h-10 px-3 rounded-lg border border-ink-200 bg-surface text-sm
                     focus:outline-none focus:ring-2 focus:ring-brand-100 focus:border-brand-500
                     transition disabled:opacity-60"
        />
      </label>
      <label className="block">
        <span className="text-[11px] uppercase tracking-wider text-ink-500 font-semibold">Password</span>
        <input
          name="password"
          type="password"
          autoComplete="current-password"
          required
          className="mt-1 w-full h-10 px-3 rounded-lg border border-ink-200 bg-surface text-sm
                     focus:outline-none focus:ring-2 focus:ring-brand-100 focus:border-brand-500
                     transition disabled:opacity-60"
        />
      </label>
      <SubmitButton />
      {pending && (
        <p className="text-[11px] text-ink-400 text-center pt-1">
          Checking your details and loading the dashboard…
        </p>
      )}
    </fieldset>
  );
}
