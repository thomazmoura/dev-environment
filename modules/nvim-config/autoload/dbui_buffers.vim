" dadbod-ui's Buffers list (and its drawing, newest first), its databases' connections, and
" dadbod's query of a result, for lua/config/dbui_buffers.lua and after/ftplugin/dbui.lua.
" All live in Vimscript dictionaries, which a call from Lua would only get a copy of, so they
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

" An entry's time, from the stamp its name ends with (and the -2, -3... of a second one in the
" same second), as a string that sorts in time order. '' for a file without one
function! s:stamp(file) abort
  let parts = matchlist(fnamemodify(a:file, ':t'), '\(\d\{4}\%(-\d\d\)\{5}\)\%(-\(\d\+\)\)\?$')
  return empty(parts) ? '' : printf('%s-%04d', parts[1], str2nr(parts[2]))
endfunction

" A Buffers list newest first: by stamp, then later in the list first (the ones added this
" session go at its end); files without a stamp last
function! s:newest_first(list) abort
  let items = map(copy(a:list), {i, file -> [s:stamp(file), i, file]})
  call sort(items, {a, b -> a[0] ==# b[0] ? b[1] - a[1] : (a[0] <# b[0] ? 1 : -1)})
  return map(items, 'v:val[2]')
endfunction

" dadbod-ui's drawer._render_buffers_section, listing the entries newest first. Only the
" drawing changes: its list keeps dadbod-ui's order, oldest first
function! dbui_buffers#render_buffers_section(db) abort dict
  let buffers = a:db.buffers
  call self.add('Buffers ('.len(buffers.list).')', 'toggle', 'buffers', self.get_toggle_icon('buffers', buffers), a:db.key_name, 1, { 'expanded': buffers.expanded })
  if !buffers.expanded
    return
  endif
  for buf in s:newest_first(buffers.list)
    let buflabel = self.get_buffer_name(a:db, buf)
    if self.dbui.is_tmp_location_buffer(a:db, buf)
      let buflabel .= ' *'
    endif
    call self.add(buflabel, 'open', 'buffer', g:db_ui_icons.buffers, a:db.key_name, 2, { 'file_path': buf })
  endfor
endfunction

" The drawer opening (after/ftplugin/dbui.lua, before its first render): its Buffers section
" drawn newest first
function! dbui_buffers#newest_first() abort
  let drawer = s:drawer()
  if !empty(drawer)
    let drawer._render_buffers_section = function('dbui_buffers#render_buffers_section')
  endif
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

" The key of the database named name, as dadbod-ui names a database's folder of saved
" queries. '' without the drawer or that database
function! dbui_buffers#key_named(name) abort
  let drawer = s:drawer()
  if empty(drawer)
    return ''
  endif
  for db in values(drawer.dbui.dbs)
    if db.name ==# a:name
      return db.key_name
    endif
  endfor
  return ''
endfunction

" The current buffer, an entry or saved query opened without a connection, set up as dadbod-ui sets up the
" query buffers it opens: b:db (connecting the database first, when it isn't yet),
" b:dbui_db_key_name, the filetype and <Plug>(DBUI_ExecuteQuery). file is the file as
" dadbod-ui spells it in its lists. Whether it got a connection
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
