" vim-dadbod's sqlserver adapter, with the passwords kept in locksmith.nvim. The vim-dadbod
" spec in lua/plugins/database.lua points sqlserver: URLs here (g:db_adapter_sqlserver).
" Each function calls dadbod's own with the URL's password filled in by
" lua/config/dadbod_locksmith.lua: saved, or asked once and saved when the server takes it.
" Every function of dadbod's adapter needs one here: dadbod finds none it does not list.

" go-sqlcmd asks for a missing password through liner, which fails without a TTY, so the
" password always comes from here, in the URL (SQLCMDPASSWORD for sqlcmd)
function! s:with_password(url) abort
  let url = v:lua.require'config.dadbod_locksmith'.with_password(a:url)
  if url is v:null
    throw 'DB: no password typed for ' . a:url
  endif
  return url
endfunction

" When dadbod asks for the password itself: a refused login only, not "Login timeout
" expired" (its default, auth\|login, takes an unreachable server for a wrong password)
function! sqlserver_locksmith#auth_pattern() abort
  return 'login failed'
endfunction

" What db#connect runs to try the login. Nothing (v:false) when building its command, right
" before, already did: each sqlcmd is a new login, over a second on some servers
function! sqlserver_locksmith#auth_input() abort
  return v:lua.require'config.dadbod_locksmith'.just_checked() ? v:false : "\n"
endfunction

function! sqlserver_locksmith#canonicalize(url) abort
  return db#adapter#sqlserver#canonicalize(a:url)
endfunction

function! sqlserver_locksmith#interactive(url) abort
  return db#adapter#sqlserver#interactive(s:with_password(a:url))
endfunction

" Query results for lua/config/dbout_compact.lua to lay out: values whole up to sqlcmd's
" maximum width (-y 0, unlimited, drops the column headers), unpadded (-W) and split by the
" unit separator, which no value holds, so a value with line breaks can be joined back
function! sqlserver_locksmith#input(url, in) abort
  return db#adapter#sqlserver#input(s:with_password(a:url), a:in) + ['-W', '-y', '8000', '-s', "\x1f"]
endfunction

function! sqlserver_locksmith#dbext(url) abort
  return db#adapter#sqlserver#dbext(a:url)
endfunction

function! sqlserver_locksmith#complete_database(url) abort
  return db#adapter#sqlserver#complete_database(s:with_password(a:url))
endfunction

function! sqlserver_locksmith#tables(url) abort
  return db#adapter#sqlserver#tables(s:with_password(a:url))
endfunction
