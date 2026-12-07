" dadbod-ui's Buffers list, its databases' connections, and dadbod's query of a result, for
" lua/config/dbui_buffers.lua.
" Both live in Vimscript dictionaries, which a call from Lua would only get a copy of, so they
" are changed from here.

" The drawer, or {} while DBUI was not opened yet
function! s:drawer() abort
  let drawer = db_ui#drawer#get()
  return has_key(drawer, 'dbui') ? drawer : {}
endfunction

" Takes file off a database's Buffers list (a query buffer that never ran)
function! dbui_buffers#remove(key, file) abort
  let drawer = s:drawer()
  if empty(drawer) || !has_key(drawer.dbui.dbs, a:key)
    return
  endif
  call filter(drawer.dbui.dbs[a:key].buffers.list, 'v:val !=# a:file')
  call drawer.render()
endfunction

" Puts file at the end of a database's Buffers list (a query that ran)
function! dbui_buffers#add(key, file) abort
  let drawer = s:drawer()
  if empty(drawer) || !has_key(drawer.dbui.dbs, a:key)
    return
  endif
  let buffers = drawer.dbui.dbs[a:key].buffers
  if index(buffers.list, a:file) == -1
    if empty(buffers.list)
      let buffers.expanded = 1
    endif
    call add(buffers.list, a:file)
  endif
  call drawer.render()
endfunction

" <Tab> in the drawer (after/ftplugin/dbui.lua): the buffer or saved query under the cursor
" opened in the query window, as <CR> does, with the cursor kept in the drawer
function! dbui_buffers#preview() abort
  let drawer = s:drawer()
  if empty(drawer)
    return
  endif
  let item = drawer.get_current_item()
  if get(item, 'action', '') !=# 'open' || get(item, 'type', '') !=# 'buffer'
    return
  endif
  let win = win_getid()
  call drawer.get_query().open(item, 'edit')
  call win_gotoid(win)
endfunction

" The key of the database an entry's file name starts with, as dadbod-ui names its query
" buffers: the database's name, or its slug (a name with spaces or accents), then a dash. The
" longest name wins. '' without the drawer or a database
function! dbui_buffers#key_for(name) abort
  let drawer = s:drawer()
  if empty(drawer)
    return ''
  endif
  let [key, length] = ['', 0]
  for db in values(drawer.dbui.dbs)
    for prefix in uniq([db.name, db_ui#utils#slug(db.name)])
      if len(prefix) > length && stridx(a:name, prefix . '-') == 0
        let [key, length] = [db.key_name, len(prefix)]
      endif
    endfor
  endfor
  return key
endfunction

" The current buffer, an entry opened without a connection, set up as dadbod-ui sets up the
" query buffers it opens: b:db (connecting the database first, when it isn't yet),
" b:dbui_db_key_name, the filetype and <Plug>(DBUI_ExecuteQuery). file is the entry as
" dadbod-ui spells it in its list. Whether it got a connection
function! dbui_buffers#attach(key, file) abort
  let drawer = s:drawer()
  if empty(drawer) || !has_key(drawer.dbui.dbs, a:key)
    return 0
  endif
  let db = drawer.dbui.connect(drawer.dbui.dbs[a:key])
  if empty(db.conn)
    return 0
  endif
  call drawer.get_query().setup_buffer(db, { 'existing_buffer': 1 }, a:file, 0)
  return 1
endfunction

" A run's result whose query buffer moved from file to another (lua/config/dbui_buffers.lua):
" a whole buffer runs from its file, so R in the result would run the file it left, which gets
" back the query before. Its b:db is dadbod's own query, shared with dadbod's s:inputs
function! dbui_buffers#retarget(result, from, to) abort
  let query = getbufvar(a:result, 'db', {})
  if type(query) == v:t_dict && get(query, 'input', '') ==# a:from
    let query.input = a:to
  endif
endfunction
