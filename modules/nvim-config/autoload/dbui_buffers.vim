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

function! s:collect(lines, job, data, event) abort
  call extend(a:lines, a:data)
endfunction

" The output lines of each command, all run at once; [] when CTRL-C stopped them
function! s:run_all(cmds) abort
  let [jobs, outputs] = [[], []]
  for cmd in a:cmds
    let [cmd, env] = [copy(cmd), {}]
    " The password goes in the job's environment, not in env's argv, as dadbod does
    if get(cmd, 0, '') ==# 'env'
      call remove(cmd, 0)
      while get(cmd, 0, '') =~# '^\w\+='
        let env[matchstr(cmd[0], '^\w\+')] = matchstr(cmd[0], '=\zs.*')
        call remove(cmd, 0)
      endwhile
    endif
    call add(outputs, [])
    call add(jobs, jobstart(cmd, {
          \ 'env': env,
          \ 'stdout_buffered': 1,
          \ 'on_stdout': function('s:collect', [outputs[-1]]),
          \ }))
    call chanclose(jobs[-1], 'stdin')
  endfor
  let statuses = []
  try
    let statuses = jobwait(jobs)
  finally
    if empty(statuses) || index(statuses, -2) > -1
      call map(copy(jobs), 'jobstop(v:val)')
    endif
  endtry
  if index(statuses, -2) > -1
    return []
  endif
  " Without the empty item after the last line break
  return map(outputs, {i, lines -> statuses[i] ? [] : lines[: empty(get(lines, -1, 'x')) ? -2 : -1]})
endfunction

" dadbod-ui's drawer.populate_schemas, for SQL Server with its two queries (schemas and tables)
" run at once: NeoVim is frozen meanwhile, and each sqlcmd is a login of its own
function! dbui_buffers#populate_schemas(db) abort dict
  if a:db.scheme !=# 'sqlserver' || empty(a:db.conn)
    return self._populate_schemas(a:db)
  endif
  let scheme = db_ui#schemas#get(a:db.scheme)
  let cmd = db#adapter#dispatch(a:db.conn, 'interactive') + scheme.args
  let results = s:run_all([cmd + [scheme.schemes_query], cmd + [scheme.schemes_tables_query]])
  if empty(results)
    call db_ui#notifications#warning('Tables of '.a:db.name.' not read: interrupted. R in the drawer reads them')
    return a:db
  endif
  let [schemas, tables] = results
  let by_schema = {}
  let a:db.tables.list = []
  for [schema, table] in scheme.parse_results(tables, 2)
    if !self._is_schema_ignored(schema)
      let by_schema[schema] = add(get(by_schema, schema, []), table)
      call add(a:db.tables.list, table)
    endif
  endfor
  let a:db.schemas.list = filter(scheme.parse_results(schemas, 1), {_, schema -> !self._is_schema_ignored(schema)})
  for schema in a:db.schemas.list
    if !has_key(a:db.schemas.items, schema)
      let a:db.schemas.items[schema] = {'expanded': 0, 'tables': {'expanded': 1, 'list': [], 'items': {}}}
    endif
    let a:db.schemas.items[schema].tables.list = sort(get(by_schema, schema, []))
    call self.populate_table_items(a:db.schemas.items[schema].tables)
  endfor
  return a:db
endfunction

" dadbod-ui's query.setup_buffer, connecting a database whose connection failed or was
" interrupted (CTRL-C) first. dadbod-ui would leave b:db empty: no database for the SQL
" language servers, and the completion freezing NeoVim on a connection nothing else gets
function! dbui_buffers#setup_buffer(db, ...) abort dict
  if empty(a:db.conn)
    let drawer = s:drawer()
    call drawer.dbui.connect(a:db)
    if !empty(a:db.conn)
      call drawer.populate(a:db)
      call drawer.render()
    endif
  endif
  return call(self._setup_buffer, [a:db] + a:000, self)
endfunction

" The drawer opening (after/ftplugin/dbui.lua): both of the above in place of dadbod-ui's
function! dbui_buffers#connections() abort
  let drawer = s:drawer()
  if empty(drawer)
    return
  endif
  if !has_key(drawer, '_populate_schemas')
    let drawer._populate_schemas = drawer.populate_schemas
    let drawer.populate_schemas = function('dbui_buffers#populate_schemas')
  endif
  let query = drawer.get_query()
  if !has_key(query, '_setup_buffer')
    let query._setup_buffer = query.setup_buffer
    let query.setup_buffer = function('dbui_buffers#setup_buffer')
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
