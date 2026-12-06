try { run '/usr/bin/false'; say 'no error'; CATCH { default { say .^name; say .message; say .proc.exitcode } } }
try { shell 'exit 2'; say 'no error'; CATCH { default { say .^name; say .message } } }
try { run '/usr/bin/true'; say 'ran'; CATCH { default { say .^name } } }
