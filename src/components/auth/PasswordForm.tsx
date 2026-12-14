"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";

export function PasswordForm({ action }: { action: "request" | "reset" }) {
  const [value, setValue] = useState("");
  const [confirm, setConfirm] = useState("");
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);
  const reset = action === "reset";
  const title = reset ? "Reset password" : "Forgot password";

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    if (reset && value !== confirm) {
      setError("The passwords must match.");
      return;
    }
    setLoading(true);
    try {
      const response = await fetch("/api/auth/password", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(reset ? { action, password: value } : { action, email: value }),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error);
      setMessage(result.message);
      setValue("");
      setConfirm("");
    } catch (error) {
      setError(error instanceof Error ? error.message : "Unable to complete this request.");
    } finally {
      setLoading(false);
    }
  }

  const fieldClass = "w-full h-11 px-4 rounded-xl border border-[#E7E7E7] bg-white text-sm";
  return (
    <main className="min-h-screen grid place-items-center px-4 bg-[#FAFAFA] text-[#090909]">
      <div className="w-full max-w-md rounded-3xl border border-[#E7E7E7] p-8 bg-white space-y-5">
        <h1 className="text-xl font-bold">{title}</h1>
        {message ? <p role="status" className="text-sm">{message}</p> : (
          <form onSubmit={submit} className="space-y-4">
            {error && <p role="alert" className="text-sm">{error}</p>}
            <label className="block text-sm space-y-1">
              <span>{reset ? "New password" : "Email address"}</span>
              <input className={fieldClass} required type={reset ? "password" : "email"}
                minLength={reset ? 8 : undefined}
                autoComplete={reset ? "new-password" : "email"}
                value={value} onChange={(event) => setValue(event.target.value)} />
            </label>
            {reset && <label className="block text-sm space-y-1">
              <span>Confirm password</span>
              <input className={fieldClass} required type="password" autoComplete="new-password"
                value={confirm} onChange={(event) => setConfirm(event.target.value)} />
            </label>}
            <button className="w-full rounded-full bg-black text-white p-3 text-sm" disabled={loading}>
              {loading ? "Please wait…" : reset ? "Update password" : "Send recovery email"}
            </button>
          </form>
        )}
        <Link href="/login" className="text-sm underline">Back to sign in</Link>
      </div>
    </main>
  );
}
