function s:Bound(min, n, max)
	return max([a:min, min([a:n, a:max])])
endfunc

function s:BufWin(b)
	return get(filter(range(1, winnr('$')), 'winbufnr(v:val) == a:b'), 0)
endfunc

function s:FileWin(name)
	let path = s:Path(a:name)
	return get(filter(range(1, winnr('$')),
		\ 's:Path(bufname(winbufnr(v:val))) == path'), 0)
endfunc

function s:Sel()
	let text = getreg('"')
	let type = getregtype('"')
	let view = winsaveview()
	silent normal! gv""y
	let sel = [getreg('"'), getregtype('"')]
	call winrestview(view)
	call setreg('"', text, type)
	return sel
endfunc

function s:Path(name)
	let path = a:name == '' ? '' : simplify(fnamemodify(a:name, ':p'))
	return path !~ '^/*$' ? substitute(path, '/*$', '', '') : path
endfunc

function s:Name(path)
	let name = fnamemodify(a:path, ':p:~:.')
	if isdirectory(a:path)
		if name == ''
			let name = '.'
		endif
		if name !~ '/$'
			let name .= '/'
		endif
	endif
	return name
endfunc

function s:FiletypeDetect(w)
	redir => ft
	silent filetype
	redir END
	if ft =~ 'detection:ON'
		call win_execute(a:w, 'filetype detect')
	endif
endfunc

function s:Jobs(p)
	return filter(copy(s:jobs), type(a:p) == type(0)
		\ ? 'v:val.buf == a:p'
		\ : 'v:val.cmd =~ a:p')
endfunc

function AcmeStatusBox()
	return &modifiable && &modified ? "\u2593" : "\u2591"
endfunc

function AcmeStatusDir()
	return fnamemodify(get(s:cwd, bufnr(), getcwd(0)), ':p:~:.')
endfunc

function AcmeStatusFile()
	return s:Name(expand('%'))
endfunc

function AcmeStatusScratch()
	let b = bufnr()
	let s = get(s:scratch, b, {})
	let t = s:Jobs(b) != [] ? '' : s.title != '' ? s.title : 'Scratch'
	return fnamemodify(s:cwd[b] . '/+' . t, ':~:.')
endfunc

function AcmeStatusName()
	let b = bufnr()
	if term_getstatus(b) != ''
		return '%{AcmeStatusDir()}%F '
	elseif has_key(s:scratch, b)
		return '%{AcmeStatusScratch()}'
	elseif &buftype != '' && &buftype != 'nowrite'
		return '%f '
	else
		return '%{AcmeStatusFile()} '
	endif
endfunc

function AcmeStatusFlags()
	return '%h%r'
endfunc

function AcmeStatusJobs()
	return join(map(s:Jobs(bufnr()), '"{".v:val.cmd."}"'), '')
endfunc

function AcmeStatusRuler()
	return &ruler ? &ruf != '' ? ' '.&ruf : ' %-14(%l,%c%V%) %P' : ''
endfunc

function AcmeStatusWin()
	return ' %2('.winnr().'%)'
endfunc

function s:Started(job, buf, cmd)
	call add(s:jobs, {
		\ 'buf': a:buf,
		\ 'h': a:job,
		\ 'cmd': type(a:cmd) == type([]) ? join(a:cmd) : a:cmd,
		\ 'killed': 0,
	\ })
	redrawstatus!
endfunc

function s:RemoveJob(i, status)
	let job = remove(s:jobs, a:i)
	redrawstatus!
	if has_key(s:scratch, job.buf)
		let w = s:BufWin(job.buf)
		call s:FiletypeDetect(win_getid(w))
		if s:Jobs(job.buf) == [] && s:lastreceiver == job.buf
			let s:lastreceiver = 0
		endif
	else
		checktime
		call s:ReloadDirs()
		let sig = job_info(job.h).termsig
		if a:status == 0
			echo 'Done:' job.cmd
		elseif sig != '' && !job.killed
			let name = bufname(ch_getbufnr(job.h, 'out'))
			call s:ErrorOpen(name, [toupper(sig).': '.job.cmd])
		endif
	endif
endfunc

function s:Exited(job, status)
	for i in range(len(s:jobs))
		if s:jobs[i].h == a:job
			call s:RemoveJob(i, a:status)
			break
		endif
	endfor
endfunc

function s:Kill(p)
	for job in s:Jobs(a:p)
		let ch = job_getchannel(job.h)
		if string(ch) != 'channel fail'
			call ch_close(ch)
		endif
		call job_stop(job.h)
		let job.killed = 1
	endfor
endfunc

command -nargs=? K call s:Kill(<q-args> != '' ? <q-args> : bufnr())

function s:Expand(s)
	return substitute(a:s, '\v^\t+',
		\ '\=repeat(" ", len(submatch(0)) * 8)', '')
endfunc

function s:Send(w, inp)
	let b = winbufnr(a:w)
	if !s:IsReceiver(b)
		return
	endif
	let inp = split(a:inp, '\n')
	if has_key(s:scratch, b)
		if !get(s:scratch[b], 'cleared')
			call win_execute(a:w, 'normal! G')
		endif
		let job = s:Jobs(b)[0].h
		call ch_setoptions(job, {'callback': ''})
		call ch_sendraw(job, join(inp, "\n")."\n")
	else
		if term_getstatus(b) =~ '\v<normal>'
			if a:w == win_getid()
				exe 'norm! i'
			else
				exe 'norm! '. win_id2win(a:w)."\<C-w>wi\<C-w>p"
			endif
		endif
		let inp = join(map(inp, 's:Expand(v:val)'), "\r")
		if a:inp[-1:] == "\n"
			let inp .= "\r"
		endif
		call ch_sendraw(term_getjob(b), inp)
	endif
endfunc

function s:IsReceiver(b)
	return term_getstatus(a:b) =~ 'running' ||
		\ (has_key(s:scratch, a:b) && s:Jobs(a:b) != [])
endfunc

function s:Receiver(n)
	let winbufs = uniq(sort(map(range(1, winnr('$')), 'winbufnr(v:val)')))
	let r = filter(winbufs, 's:IsReceiver(v:val)')
	if a:n != 0
		let b = winbufnr(a:n)
	elseif s:IsReceiver(bufnr())
		return win_getid()
	else
		let b = len(r) == 1 ? r[0] : s:lastreceiver
	endif
	let w = s:BufWin(b)
	if w != 0 && (a:n != 0 || len(r) == 1)
		let s:lastreceiver = b
	endif
	return w
endfunc

command -nargs=1 -range=0 S call s:Send(s:Receiver(<count>), <q-args>)

nnoremap <silent> <C-i> :<C-u>call <SID>Send(<SID>Receiver(v:count),
	\ expand('<cWORD>'))<CR>
vnoremap <silent> <C-i> :<C-u>call <SID>Send(<SID>Receiver(v:count),
	\ <SID>Sel()[0])<CR>

function s:New(cmd)
	let min = &winminheight > 0 ? 2 * &winminheight + 1 : 2
	if winheight(0) < min
		exe min.'wincmd _'
	endif
	exe a:cmd
endfunc

function s:Argv(cmd)
	return type(a:cmd) == type([]) ? a:cmd : [&shell, &shellcmdflag, a:cmd]
endfunc 

function s:ArgvAxec(cmd, cwd)
	let argv = s:Argv(a:cmd)
	return isdirectory(a:cwd.'/.acme') || filereadable(a:cwd.'/.env.sh')
		\ ? [s:avimdir.'/bin/axec'] + argv : argv
endfunc

function s:JobEnv(buf)
	return {
		\ 'ACMEVIMBUF': a:buf,
		\ 'ACMEVIMDIR': s:Dir(),
		\ 'ACMEVIMFILE': isdirectory(expand('%')) ? '.' :
			\ &buftype == '' ? expand('%:t') : '',
		\ 'COLUMNS': 80,
		\ 'LINES': 24,
	\ }
endfunc

function s:SetEnv(env)
	let old = {}
	for var in keys(a:env)
		let old[var] = getenv(var)
		call setenv(var, a:env[var])
	endfor
	return old
endfunc

function s:JobStart(cmd, outb, ctxb, opts, inp)
	let opts = {
		\ 'exit_cb': 's:Exited',
		\ 'err_io': 'out',
		\ 'out_io': 'buffer',
		\ 'out_buf': a:outb,
		\ 'out_msg': 0,
	\ }
	call extend(opts, a:opts)
	let cwd = get(a:opts, 'cwd', getcwd())
	let env = s:SetEnv(s:JobEnv(a:outb))
	let job = job_start(s:ArgvAxec(a:cmd, cwd), opts)
	call s:SetEnv(env)
	if job_status(job) == "fail"
		return
	endif
	call s:Started(job, s:BufWin(a:outb) != 0 ? a:outb : a:ctxb, a:cmd)
	if a:inp != ''
		call ch_sendraw(job, a:inp)
		call ch_close_in(job)
	endif
endfunc

function s:InDir(path, dir)
	let n = len(a:dir)
	return a:path[:n-1] == a:dir && a:path[n:] =~ '\v^(\/|$)' ? n : 0
endfunc

function s:ErrorSplitPos(name)
	let [w, match, mod] = [0, 0, '']
	let dir = fnamemodify(s:Path(a:name), ':h')
	for i in reverse(range(1, winnr('$')))
		let b = winbufnr(i)
		let p = get(s:cwd, b, s:Path(bufname(b)))
		let isdir = isdirectory(p)
		let d = isdir ? p : fnamemodify(p, ':h')
		let f = isdir ? '' : fnamemodify(p, ':t')
		let n = max([s:InDir(d, dir), s:InDir(dir, d)])
		if n > match
			let [w, match] = [i, n]
			let mod = f == 'guide' || f == '+Errors'
				\ ? 'abo' : 'bel'
		endif
	endfor
	return w != 0 ? [w, mod] : [winnr('$'), 'bel']
endfunc

function s:ErrorLoad(name)
	let b = bufadd(s:Name(s:Path(a:name)))
	if !bufloaded(b)
		call bufload(b)
		call setbufvar(b, '&bufhidden', 'unload')
		call setbufvar(b, '&buftype', 'nowrite')
		call setbufvar(b, '&swapfile', 0)
	endif
	return b
endfunc

function s:ErrorOpen(name, ...)
	let p = win_getid()
	let w = s:FileWin(a:name)
	if w != 0
		exe w.'wincmd w'
	else
		let [w, mod] = s:ErrorSplitPos(a:name)
		exe w.'wincmd w'
		let b = s:ErrorLoad(a:name)
		for job in s:jobs
			if ch_getbufnr(job.h, 'out') == b && job.buf != b
				let job.buf = b
			endif
		endfor
		call s:New(mod.' sb '.b)
	endif
	if a:0 == 0
	elseif line('$') == 1 && getline(1) == ''
		call setline(1, a:1)
	else
		call append('$', a:1)
	endif
	normal! G0
	if fnamemodify(bufname(winbufnr(p)), ':t') != 'guide'
		exe win_id2win(p).'wincmd w'
	endif
endfunc

function s:ErrorCb(b, ch, msg)
	call s:ErrorOpen(bufname(a:b))
	call ch_setoptions(a:ch, {'callback': ''})
endfunc

function s:ErrorExec(cmd, dir, b, inp)
	let name = '+Errors'
	let opts = {'in_io': (a:inp != '' ? 'pipe' : 'null')}
	if a:dir != ''
		let name = a:dir.'/'.name
		let opts.cwd = a:dir
	endif
	silent! wall
	let b = s:ErrorLoad(name)
	let opts.callback = function('s:ErrorCb', [b])
	call s:JobStart(a:cmd, b, a:b, opts, a:inp)
endfunc

function s:System(cmd, dir, inp)
	let owd = chdir(a:dir)
	let env = s:SetEnv(s:JobEnv(''))
	let out = system(s:ArgvAxec(a:cmd, '.'), a:inp)
	call s:SetEnv(env)
	call chdir(owd)
	return out
endfunc

function s:Filter(cmd, dir, inp)
	call setreg('"', s:System(a:cmd, a:dir, a:inp[0]), a:inp[1])
	normal! gv""p
endfunc

function s:Read(cmd, dir, inp)
	let end = getcurpos()[4] > strdisplaywidth(getline('.'))
	call setreg('"', s:System(a:cmd, a:dir, a:inp), 'c')
	exe 'normal! ""'.(end ? 'p' : 'P')
endfunc

function s:ParseCmd(cmd)
	let io = matchstr(a:cmd, '\v^([<>|^]|\s)+')
	let cmd = trim(a:cmd[len(io):])
	return [cmd, io]
endfunc

function s:Run(cmd, dir, b, vis)
	let [cmd, io] = s:ParseCmd(a:cmd)
	if cmd == ''
		return
	endif
	let sel = s:Sel()
	if io !~ '[>|]'
		if a:vis && io !~ '[<]'
			let cmd .= ' '.shellescape(trim(sel[0], "\r\n", 2))
		endif
		let sel[0] = ''
	endif
	if io =~ '|' || (a:vis && io =~ '<')
		call s:Filter(cmd, a:dir, sel)
	elseif io =~ '<'
		call s:Read(cmd, a:dir, sel[0])
	elseif io =~ '\^'
		call s:ScratchExec(cmd, a:dir, sel[0], '')
	else
		call s:ErrorExec(cmd, a:dir, a:b, sel[0])
	endif
endfunc

function s:ShComplete(arg, line, pos)
	return uniq(sort(getcompletion(a:arg, 'shellcmd') +
		\ s:FileComplete(a:arg, a:line, a:pos)))
endfunc

command -bang -nargs=1 -complete=customlist,s:ShComplete -range R
	\ call s:Run(<q-args>, s:ExeDir(<bang>0), bufnr(), 0)

function g:Tapi_lcd(_, path)
	let s:cwd[bufnr()] = a:path
endfunc

function s:InsTerms()
	for w in s:escterms
		if term_getstatus(winbufnr(w)) =~ '\v<normal>'
			call win_execute(w, 'norm! i')
		endif
	endfor
	let s:escterms = []
endfunc

function s:Term(cwd, ...)
	let opts = {'cwd': a:cwd}
	if a:0 > 0
		let cmd = a:000
	else
		let cmd = [$SHELL]
		let opts.term_finish = 'close'
	endif
	let opts.term_name = '!'.cmd[0]
	call s:New('')
	call term_start(s:ArgvAxec(cmd, a:cwd), opts)
	let s:cwd[bufnr()] = a:cwd
endfunc

command -bang -nargs=* -complete=customlist,s:ShComplete T
	\ call s:Term(s:ExeDir(<bang>0), <f-args>)

function s:ScratchNew(title, dir)
	let buf = ''
	for b in keys(s:scratch)
		if !bufloaded(str2nr(b))
			let buf = b
			break
		endif
	endfor
	if buf != ''
		call s:New('sp | b '.buf)
	else
		call s:New('new')
	endif
	setl bufhidden=unload buftype=nofile nobuflisted noswapfile
	let s:cwd[bufnr()] = s:Path(a:dir != '' ? a:dir : getcwd())
	let s:scratch[bufnr()] = {'title': a:title}
endfunc

function s:ScratchCb(b, ch, msg)
	let w = s:BufWin(a:b)
	if w != 0
		let w = win_getid(w)
		if line('$', w) > 1
			call win_execute(w, 'noa normal! gg0')
			call ch_setoptions(a:ch, {'callback': ''})
		endif
	endif
endfunc

function s:ScratchExec(cmd, dir, inp, title)
	call s:ScratchNew(a:title, a:dir)
	let b = bufnr()
	let opts = {
		\ 'callback': function('s:ScratchCb', [b]),
		\ 'in_io': 'pipe',
	\ }
	if a:dir != ''
		let opts.cwd = a:dir
	endif
	call s:JobStart(a:cmd, b, b, opts, a:inp)
endfunc

function s:Exec(cmd)
	silent! call job_start(s:Argv(a:cmd), {
		\ 'err_io': 'null',
		\ 'in_io': 'null',
		\ 'out_io': 'null',
	\ })
endfunc

function s:BufWidth(b)
	let width = -1
	for w in range(1, winnr('$'))
		if winbufnr(w) == a:b && (width == -1 || width > winwidth(w))
			let width = winwidth(w)
		endif
	endfor
	return width
endfunc

function s:Columnate(words, width)
	let space = 2
	let wordw = map(copy(a:words), 'strwidth(v:val)')
	let ncol = min([len(a:words), a:width / max([5, min(wordw[1:])])])
	while ncol > 1
		let nrow = (len(a:words) + ncol - 1) / ncol
		let colw = map(range(ncol), {i, _ ->
			\ max(slice(wordw, i * nrow, (i + 1) * nrow))})
		let width = reduce(colw, {n, v -> n + v}, (ncol - 1) * space)
		if width > a:width
			let ncol -= 1
			continue
		endif
		let lines = repeat([''], nrow)
		for i in range(len(a:words))
			let sep = i + nrow >= len(a:words) ? '' :
				\ repeat(' ', colw[i / nrow] - wordw[i] + space)
			let lines[i % nrow] .= a:words[i] . sep
		endfor
		return lines
	endwhile
	return a:words
endfunc

function s:ListDir()
	let dir = expand('%')
	if !isdirectory(dir) || !&modifiable
		return
	endif
	let lst = ['..'] + readdir(dir, 1, {'sort': 'collate'})
	call map(lst, 'isdirectory(dir."/".v:val) ? v:val."/" : v:val')
	let width = s:BufWidth(bufnr())
	let lst = s:Columnate(lst, width)
	call setline(1, lst)
	if len(lst) < line('$')
		silent exe len(lst)+1.',$d _'
	endif
	setl bufhidden=unload buftype=nowrite noswapfile
	let s:dirwidth[bufnr()] = width
endfunc

function s:ReloadDirs(...)
	let done = {}
	for w in range(1, winnr('$'))
		let b = winbufnr(w)
		if !has_key(done, b) && (a:0 == 0 || (w != a:1 &&
			\ s:BufWidth(b) != get(s:dirwidth, b)))
			let done[b] = 1
			call win_execute(win_getid(w), 'noa call s:ListDir()')
		endif
	endfor
endfunc

function s:Startup()
	let w = winnr()
	if argc(-1) == 0
		e .
		let w = 0
	endif
	call s:ReloadDirs(w)
endfunc

function s:Goto(pos)
	if a:pos =~ '^\v\d+([:,]\d+)?$'
		let pos = split(a:pos, '[:,]')
		if pos[0] > line('$')
			return
		endif
		exe 'normal!' pos[0].'G'
		if len(pos) > 1
			let col = strdisplaywidth(getline('.')[:pos[1]-1])
			exe 'normal!' col.'|'
		endif
	elseif a:pos =~ '^[/?]'
		let [i, n] = [1, len(a:pos)]
		while i < n && a:pos[i] != a:pos[0]
			let i += 1 + (a:pos[i] == '\')
		endwhile
		exe 'normal!' (a:pos[0] == '/' ? 'gg' : 'G$')
		call search(a:pos[1:i-1], a:pos[0] == '?' ? 'b' : 'c')
	endif
endfunc

function s:FileOpen(name, pos)
	let path = s:Path(a:name)
	let w = s:FileWin(resolve(path))
	if w != 0
		exe w.'wincmd w'
	elseif isdirectory(expand('%')) && isdirectory(path)
		exe 'edit' s:Name(path)
	else
		call s:New('new '.s:Name(path))
	endif
	call s:Goto(a:pos)
endfunc

function s:Match(text, click, pat)
	let isf = &isfname
	if a:click <= 0
		set isfname=1-255
		let p = '\v^%('.a:pat.')$'
	else
		set isfname+=^:,^=
		let p = '\v%<'.(a:click+1).'c%('.a:pat.')%>'.a:click.'c'
	endif
	let m = matchlist(a:text, p)
	let &isfname = isf
	return m
endfunc

function s:Dir()
	" Expanding '%:p:h' in a dir buf gives the dir not its parent!
	let dir = get(s:cwd, bufnr(), expand('%:p:h'))
	return isdirectory(dir) ? dir : getcwd()
endfunc

function s:PrjDir()
	let dir = s:Dir()
	let dotacme = s:Path(finddir('.acme', dir.';'))
	if dotacme != ''
		return fnamemodify(dotacme, ':h')
	endif
	let guide = s:Path(findfile('guide', dir.';'))
	if guide != '' && guide != fnamemodify('~/guide', ':p')
		return fnamemodify(guide, ':h')
	endif
	return ''
endfunc

function s:ExeDir(prj)
	if !a:prj
		return s:Dir()
	endif
	let prj = s:PrjDir()
	if prj != ''
		return prj
	endif
	return getcwd()
endfunc

function s:CtxDirs()
	let ctx = []
	let dir = s:Dir()
	if &buftype != ''
		let [t, q] = ['ing directory:? ', "[`'\"]"]
		let l = searchpair('\vEnter'.t.q, '', '\vLeav'.t.q, 'nW',
			\ '', 0, 50)
		let m = matchlist(getline(l), '\vLeav'.t.q.'(.+)'.q)
		if m != []
			let d = m[1][0] == '/' ? m[1] : dir.'/'.m[1]
			let dir = isdirectory(d) ? d : dir
		endif
	endif
	let prj = s:PrjDir()
	if prj != ''
		call add(ctx, prj)
	elseif dir =~ '\v\/\.git(\/|$)'
		let owd = chdir(dir)
		let out = system(['git', 'rev-parse', '--show-toplevel'])
		if owd != ''
			call chdir(owd)
		endif
		let d = trim(out, "\r\n")
		if !isdirectory(d)
			let d = substitute(dir, '\v\/\.git(\/.*)?', '', '')
		endif
		call add(ctx, d)
	endif
	return [dir] + ctx
endfunc

function s:IsBinary(file)
	return join(readfile(a:file, '', 4096), '') =~ '\n'
endfunc

function AcmeOpen(name, pos)
	for f in a:name == '' ? [] : a:name =~ '^[~/]' ? [a:name] :
		\ map(copy(s:plumbdirs), 'v:val."/".a:name')
		let f = fnamemodify(f, ':p')
		if isdirectory(f)
			call s:FileOpen(f, '')
		elseif !filereadable(f)
			if s:plumbclick > 0 || a:pos != '' || a:name !~ '/' ||
				\ !isdirectory(fnamemodify(f, ':h'))
				continue
			endif
			call s:FileOpen(f, '')
		elseif !s:IsBinary(f)
			call s:FileOpen(f, a:pos)
		else
			call s:Exec('xdg-open '.shellescape(f))
		endif
		return 1
	endfor
	return 0
endfunc

function s:RgOpen(pos)
	if s:plumbclick <= 0
		return 0
	endif
	call win_execute(s:plumbwin,
		\ 'let s:l = search("\\v^(\\s*(\\d+[-:]|\\-\\-$))@!", "bnW")')
	let f = getbufoneline(winbufnr(s:plumbwin), s:l)
	if f != ''
		return AcmeOpen(f, a:pos)
	endif
endfunc

function s:ExeOpen(cmd)
	for dir in a:cmd =~ '/' ? [] : [s:plumbdirs[0].'/.acme', '']
		let path = exepath(dir.(dir != '' ? '/' : '').a:cmd)
		if path == ''
		elseif !s:IsBinary(path)
			call s:FileOpen(path, '')
			return 1
		elseif filereadable(path.'.c')
			call s:FileOpen(path.'.c', '')
			return 1
		endif
	endfor
	return 0
endfunc

function AcmeExec(title, cmd, ...)
	let cmd = a:cmd
	for arg in a:000
		let cmd .= ' '.shellescape(arg)
	endfor
	let owd = chdir(s:plumbdirs[0])
	let outp = systemlist(cmd)
	if owd != ''
		call chdir(owd)
	endif
	if v:shell_error == 0
		if a:title != ''
			call s:ScratchNew(a:title, s:plumbdirs[0])
			call setline('$', outp)
			call s:FiletypeDetect(win_getid())
		endif
		return 1
	endif
endfunc

let s:plumbing = [
	\ ['(\f+)[:\[(]+(\d+%([:,]\d+)?|[/?].+)', {m -> AcmeOpen(m[1], m[2])}],
	\ ['[Ff]ile "([^"]+)", line (\d+)', {m -> AcmeOpen(m[1], m[2])}],
	\ ['\f+', {m -> AcmeOpen(m[0], '')}],
	\ ['^\s*(\d+)[-:]', {m -> s:RgOpen(m[1])}],
	\ [],
	\ ['\f+', {m -> s:ExeOpen(m[0])}],
	\ ['\d+%([:,]\d+)?', {m -> s:Goto(m[0])}],
\ ]

function s:Open(text, click, dirs, win)
	let s:plumbclick = a:click
	let s:plumbdirs = a:dirs
	let s:plumbwin = a:win
	let rc = index(s:plumbing, [])
	for [pat, Handler] in s:plumbing[0:rc-1] +
		\ get(g:, 'acme_plumbing', []) + s:plumbing[rc+1:]
		let m = s:Match(a:text, a:click, pat)
		if m != [] && call(Handler, [m])
			return 1
		endif
	endfor
endfunc

function s:FileComplete(arg, line, pos)
	let dir = s:ExeDir(a:line =~ '\v<[ORT]\!%<'.(a:pos+2).'c')
	let p = a:arg =~ '^[~/]' ? a:arg : dir.'/'.a:arg
	let p = fnamemodify(p, ':p')
	if a:arg =~ '[^/]$'
		let p = substitute(p, '/*$', '', '')
	endif
	return map(glob(p.'*', 1, 1), {_, f ->
		\ a:arg.(f[len(p):]).(isdirectory(f) ? '/' : '')})
endfunc

command -bang -nargs=_ -complete=customlist,s:FileComplete O
	\ call s:Open(expand(<q-args>), 0, [s:ExeDir(<bang>0)], win_getid())

nnoremap <silent> <C-m> :<C-u>call <SID>Open(getline('.'), col('.'),
	\ <SID>CtxDirs(), win_getid())<CR>
vnoremap <silent> <C-m> :<C-u>call <SID>Open(<SID>Sel()[0], -1,
	\ <SID>CtxDirs(), win_getid())<CR>

function s:InsComplete(findstart, base)
	let line = getline('.')
	let pos = col('.') - 1
	if a:findstart
		while pos > 0 && line[pos - 1] =~ '\f'
			let pos -= 1
		endwhile
		return pos
	else
		return s:FileComplete(a:base, '', 0)
	endif
endfunc

inoremap <expr> <silent> <C-f> pumvisible() ? "\<C-n>" :"\<C-x>\<C-u>"

function s:WinCol(w)
	let col = [a:w]
	let w = win_id2win(a:w) - 1
	while w > 0 && winwidth(w) == winwidth(a:w) &&
		\ win_screenpos(w)[1] == win_screenpos(a:w)[1]
		call insert(col, win_getid(w))
		let w -= 1
	endwhile
	let w = win_id2win(a:w) + 1
	while w <= winnr('$') && winwidth(w) == winwidth(a:w) &&
		\ win_screenpos(w)[1] == win_screenpos(a:w)[1]
		call add(col, win_getid(w))
		let w += 1
	endwhile
	return col
endfunc

function s:RestWinVars(w, vars)
	let vars = getwinvar(a:w, '&')
	for v in keys(a:vars)
		if v == 'scroll'
			" Prevent E49
			continue
		endif
		if !has_key(vars, v) || vars[v] != a:vars[v]
			call setwinvar(a:w, '&'.v, a:vars[v])
		endif
	endfor
endfunc
	
function s:MoveWin(w, other, below)
	let w = win_getid()
	let p = win_getid(winnr('#'))
	noa exe (win_id2win(a:w)).'wincmd w'
	let col = s:WinCol(a:w)
	let [i, j] = [index(col, a:w), index(col, a:other)]
	if j != -1
		for key in repeat(i > j ? ['k', 'x'] : ['x', 'j'], abs(i - j))
			noa exe "normal! \<C-w>".key
		endfor
		noa exe win_id2win(p).'wincmd w'
		noa exe win_id2win(w).'wincmd w'
		call s:Layout(s:WinCol(a:w))
	else
		let minimized = s:Minimized(a:w)
		let v = winsaveview()
		let vars = getwinvar(0, '&')
		noa exe win_id2win(a:other).'wincmd w'
		noa call s:New((a:below ? 'bel' : 'abo').' sb '.winbufnr(a:w))
		let nw = win_getid()
		call s:RestWinVars(nw, vars)
		call winrestview(v)
		let s:minimized[nw] = minimized
		noa exe win_id2win(p != a:w ? p : nw).'wincmd w'
		noa exe win_id2win(w != a:w ? w : nw).'wincmd w'
		noa exe win_id2win(a:w).'close!'
		call remove(col, i)
		call s:Layout(col)
		call s:Layout(s:WinCol(nw))
	endif
endfunc

function s:MoveWinCol(n)
	let w = win_getid()
	let p = win_getid(winnr('#'))
	let sw = w
	for i in range(abs(a:n))
		noa exe "normal! \<C-w>".(a:n < 0 ? 'h' : 'l')
		let ww = win_getid()
		if ww == sw
			let sw = 0
			break
		endif
		let sw = ww
	endfor
	noa exe win_id2win(p).'wincmd w'
	noa exe win_id2win(w).'wincmd w'
	if sw == 0
		call s:NewCol(w, a:n)
	elseif sw != w
		call s:MoveWin(w, sw, 0)
	endif
endfunc

nnoremap <silent> <C-w>H :<C-u>call <SID>MoveWinCol(v:count1 * -1)<CR>
nnoremap <silent> <C-w>L :<C-u>call <SID>MoveWinCol(v:count1)<CR>

function s:MoveWinN(n)
	let w = win_getid()
	let col = s:WinCol(w)
	let i = index(col, w)
	let j = s:Bound(0, i + a:n, len(col) - 1)
	if i != j
		call s:MoveWin(w, col[j], a:n > 0)
	endif
endfunc

nnoremap <silent> <C-w>J :<C-u>call <SID>MoveWinN(v:count1)<CR>
nnoremap <silent> <C-w>K :<C-u>call <SID>MoveWinN(v:count1 * -1)<CR>

function s:NewCol(w, dir)
	let col = s:WinCol(a:w)
	let w = win_getid()
	let p = win_getid(winnr('#'))
	noa exe win_id2win(a:w).'wincmd w'
	noa exe "normal! \<C-w>".(a:dir < 0 ? 'H' : 'L')
	noa exe win_id2win(p).'wincmd w'
	noa exe win_id2win(w).'wincmd w'
	call remove(col, index(col, a:w))
	call s:Layout(col)
endfunc

function s:Scroll(topline)
	let v = winsaveview()
	let v.topline = a:topline
	call winrestview(v)
endfunc

function s:LineHeight(w, l)
	" Only works without fold, number & sign columns and just with
	" line wrapping, e.g. 'nobreakindent', 'nolinebreak' & 'nolist'
	let lw = !getwinvar(a:w, '&wrap') ? 1 :
		\ strdisplaywidth(getbufoneline(winbufnr(a:w), a:l))
	let ww = winwidth(a:w)
	return (max([lw, 1]) + ww - 1) / ww
endfunc

function s:Fit(col)
	for w in filter(a:col, 'win_id2win(v:val) != 0')
		let h = 0
		let wh = winheight(w)
		let top = line('$', w) + 1
		while top > 1
			let h += s:LineHeight(w, top - 1)
			if h > wh
				break
			endif
			let top -= 1
		endwhile
		if top < getwininfo(w)[0].topline
			call win_execute(w, 'noa call s:Scroll('.top.')')
		endif
	endfor
endfunc

function s:Layout(col)
	let h = reduce(a:col, {s, w -> s + winheight(w)}, 0)
	let n = len(a:col)
	for w in reverse(a:col)
		if n == 1
			break
		endif
		if s:Minimized(w)
			if fnamemodify(bufname(winbufnr(w)), ':t') == 'guide'
				call win_execute(w, 'normal! gg')
			endif
			let s = 1
		else
			let s = float2nr(h / (n * (n > s:tops ? 1.75 : 1)))
		endif
		call win_move_statusline(win_id2win(w) - 1, winheight(w) - s)
		let h -= s
		let n -= 1
	endfor
	call timer_start(0, {_ -> s:Fit(a:col)})
endfunc

function s:Minimized(w)
	let isguide = fnamemodify(bufname(winbufnr(a:w)), ':t') == 'guide'
	return get(s:minimized, a:w, isguide)
endfunc

function s:Minimize(w)
	let col = s:WinCol(a:w)
	if index(col, a:w) == 0
		let s:tops = s:tops == 1 ? 2 : 1
	else
		let s:minimized[a:w] = winheight(a:w) > 1
	endif
	call s:Layout(col)
endfunc

nnoremap <silent> <C-w>, :<C-u>call <SID>Minimize(win_getid(v:count != 0
	\ ? v:count : winnr()))<CR>

function s:Zoom(w)
	let col = s:WinCol(a:w)
	if index(col, a:w) != 0
		let w = win_getid()
		if a:w != w && index(col, w) != -1
			exe win_id2win(a:w).'wincmd w'
		endif
		call s:MoveWin(a:w, col[0], 0)
		return
	endif
	for w in col[1:]
		let s:minimized[w] = 1
	endfor
	call s:Layout(col)
endfunc

nnoremap <silent> <C-w>; :<C-u>call <SID>Zoom(win_getid(v:count != 0
	\ ? v:count : winnr()))<CR>

function s:InSel()
	let p = getpos('.')
	let v = s:visual
	return p[1] >= v[0][1] && p[1] <= v[1][1] &&
		\ (p[2] >= v[0][2] || (v[2] == 'v' && p[1] > v[0][1])) &&
		\ (p[2] <= v[1][2] || (v[2] == 'v' && p[1] < v[1][1]))
endfunc

function s:SaveVisual()
	return [getpos("'<"), getpos("'>"), visualmode()]
endfunc

function s:RestVisual(vis)
	call setpos("'<", a:vis[0])
	call setpos("'>", a:vis[1])
	if a:vis[0][1] != 0
		let v = winsaveview()
		silent! exe "normal! `<".a:vis[2]."`>\<Esc>"
		call winrestview(v)
	endif
endfunc

function s:PreClick(mode)
	let s:click = getmousepos()
	let s:clickmode = a:mode
	let s:clickstatus = s:click.line == 0 ? win_id2win(s:click.winid) : 0
	let s:clickwin = win_getid()
endfunc

function AcmeClick()
	if s:clickstatus != 0 || s:click.winid == 0
		return
	endif
	exe "normal! \<LeftMouse>"
	let s:visual = s:SaveVisual()
	let s:clicksel = s:clickmode == 'v' && win_getid() == s:clickwin &&
		\ s:InSel()
	if term_getstatus(bufnr()) == 'running'
		call add(s:escterms, win_getid())
		call feedkeys("\<C-w>N\<LeftMouse>", 'in')
	endif
endfunc

function s:MiddleMouse(mode)
	call s:PreClick(a:mode)
	call AcmeClick()
endfunc

function s:MiddleRelease(click)
	if s:click.winid == 0
		" below last win
	elseif s:clickstatus != 0
		let p = getmousepos()
		if s:click.winrow <= winheight(s:click.winid)
			" vertical separator
		elseif p.winid != s:click.winid ||
			\ p.winrow <= winheight(p.winid)
			" off the statusline
		elseif p.wincol < 3
			exe win_id2win(p.winid).'close!'
		endif
	else
		exe "normal! \<LeftRelease>"
		let cmd = a:click <= 0 || s:clicksel
			\ ? s:Sel()[0] : expand('<cWORD>')
		let vis = s:clickmode == 'v' && (a:click <= 0 || !s:clicksel)
		call s:RestVisual(s:visual)
		let b = bufnr()
		let dir = s:Dir()
		let w = win_getid()
		exe win_id2win(s:clickwin).'wincmd w'
		if s:IsReceiver(b)
			if w != s:clickwin && s:clickmode == 'v' && a:click > 0
				let cmd = s:Sel()[0]
			endif
			call s:Send(w, cmd)
		else
			call s:Run(cmd, dir, b, vis)
		endif
	endif
	call s:InsTerms()
endfunc

function s:RightMouse(mode)
	call s:PreClick(a:mode)
	call AcmeClick()
endfunc

function s:RightRelease(click)
	if s:click.winid == 0
		" below last win
	elseif s:clickstatus != 0
		let p = getmousepos()
		if s:click.winrow <= winheight(s:click.winid)
			" vertical separator
		elseif p.winid != 0 && p.winid != s:click.winid
			let my = (winheight(p.winid) + 1) / 2
			call s:MoveWin(s:click.winid, p.winid, p.winrow > my)
		elseif p.winid != s:click.winid ||
			\ p.winrow <= winheight(p.winid)
			" off the statusline
		elseif p.wincol < 3
			call s:NewCol(p.winid, -1)
		else
			call s:Minimize(p.winid)
		endif
	else
		exe "normal! \<LeftRelease>"
		let click = s:clicksel ? -1 : a:click
		let txt = click <= 0
			\ ? trim(s:Sel()[0], "\r\n", 2) : getline('.')
		call s:RestVisual(s:visual)
		let w = win_getid()
		let dirs = s:CtxDirs()
		exe win_id2win(s:clickwin).'wincmd w'
		call s:Open(txt, click, dirs, w)
	endif
	call s:InsTerms()
endfunc

function s:TermLeftMouse()
	call s:PreClick('t')
	if s:clickstatus == 0 && s:clickwin == s:click.winid &&
		\ !term_getaltscreen(bufnr())
		return "\<C-w>N\<LeftMouse>"
	else
		return "\<LeftMouse>"
	endif
endfunc

function s:TermLeftRelease()
	exe "normal! \<LeftRelease>"
	if line('.') == line('$') && charcol('.') + 1 == charcol('$') &&
		\ term_getstatus(bufnr()) != 'finished'
		normal! i
	endif
endfunc

function s:TermMiddleMouse()
	call s:PreClick('t')
	if s:clickstatus == 0 && s:clickwin == s:click.winid &&
		\ term_getaltscreen(bufnr())
		return "\<MiddleMouse>"
	else
		call add(s:escterms, win_getid())
		return "\<C-w>N:call AcmeClick()\<CR>"
	endif
endfunc

function s:TermRightMouse()
	call s:PreClick('t')
	if s:clickstatus == 0 && s:clickwin == s:click.winid &&
		\ term_getaltscreen(bufnr())
		return "\<RightMouse>"
	else
		call add(s:escterms, win_getid())
		return "\<C-w>N:call AcmeClick()\<CR>"
	endif
endfunc
 
for m in ['', 'i']
	for n in ['', '2-', '3-', '4-']
		for c in ['Mouse', 'Drag', 'Release']
			exe m.'noremap <'.n.'Middle'.c.'> <Nop>'
			exe m.'noremap <'.n.'Right'.c.'> <Nop>'
		endfor
	endfor
	exe m.'noremap <silent> <MiddleDrag> <LeftDrag>'
	exe m.'noremap <silent> <RightDrag> <LeftDrag>'
endfor
for n in ['', '2-', '3-', '4-']
	exe 'nnoremap <silent> <'.n.'MiddleMouse>'
		\ ':call <SID>MiddleMouse("")<CR>'
	exe 'vnoremap <silent> <'.n.'MiddleMouse>'
		\ ':<C-u>call <SID>MiddleMouse("v")<CR>'
	exe 'nnoremap <silent> <'.n.'MiddleRelease>'
		\ ':call <SID>MiddleRelease(col("."))<CR>'
	exe 'tnoremap <expr> <silent> <'.n.'MiddleMouse>'
		\ '<SID>TermMiddleMouse()'
	exe 'nnoremap <silent> <'.n.'RightMouse>'
		\ ':call <SID>RightMouse("")<CR>'
	exe 'vnoremap <silent> <'.n.'RightMouse>'
		\ ':<C-u>call <SID>RightMouse("v")<CR>'
	exe 'nnoremap <silent> <'.n.'RightRelease>'
		\ ':call <SID>RightRelease(col("."))<CR>'
	exe 'tnoremap <expr> <silent> <'.n.'RightMouse>'
		\ '<SID>TermRightMouse()'
endfor
inoremap <silent> <MiddleMouse> <C-o>:call <SID>MiddleMouse('')<CR>
inoremap <silent> <MiddleRelease> <C-o>:call <SID>MiddleRelease(col('.'))<CR>
vnoremap <silent> <MiddleRelease> :<C-u>call <SID>MiddleRelease(-1)<CR>
inoremap <silent> <RightMouse> <C-o>:call <SID>RightMouse('')<CR>
inoremap <silent> <RightRelease> <C-o>:call <SID>RightRelease(col('.'))<CR>
vnoremap <silent> <RightRelease> :<C-u>call <SID>RightRelease(-1)<CR>
tnoremap <expr> <silent> <LeftMouse> <SID>TermLeftMouse()

function s:Clear(b)
	call deletebufline(a:b, 1, "$")
	if has_key(s:scratch, a:b)
		let s:scratch[a:b].cleared = 1
		for job in s:Jobs(a:b)
			call ch_setoptions(job.h, {'callback': ''})
		endfor
	endif
endfunc

function s:Edit(files, cid, cmd)
	for i in range(len(a:files))
		let new = !s:FileWin(a:files[i])
		call s:FileOpen(a:files[i], '')
		if new || (i + 1 == len(a:files) && !get(s:editbufs, a:cid))
			let b = bufnr()
			let s:editbufs[a:cid] = get(s:editbufs, a:cid) + 1
			let s:editcids[b] = add(get(s:editcids, b, []), a:cid)
			let s:editcmds[a:cid] = a:cmd
		endif
	endfor
endfunc

function s:WinInfo(w)
	let b = winbufnr(a:w)
	let insoffset = mode() =~# '^[iR]' && a:w == win_getid()
	return [getbufvar(b, '&buftype', '') != '' ? '' :
		\ fnamemodify(bufname(b), ':p'), line('.', a:w),
		\ col('.', a:w) - insoffset, line("'<", a:w), line("'>", a:w)]
endfunc

function s:BufInfo()
	let wins = [winnr()] + filter(range(1, winnr('$')), 'v:val != winnr()')
	return flatten(map(wins, 's:WinInfo(win_getid(v:val))'))
endfunc

function s:Change(b, l1, l2, lines)
	let w = win_getid(s:BufWin(a:b))
	if w == 0
		return
	endif
	let pos = getcurpos(w)
	let last = line('$', w)
	let l = s:Bound(1, a:l1 < 0 ? a:l1 + last + 2 : a:l1, last + 1)
	let n = s:Bound(0, (a:l2 < 0 ? a:l2 + last + 2 : a:l2) - l + 1,
		\ last - l + 1)
	let i = min([n, len(a:lines)])
	if i > 0
		call setbufline(a:b, l, a:lines[:i-1])
	endif
	if n < len(a:lines)
		call appendbufline(a:b, l + i - 1, a:lines[i:])
	elseif n > len(a:lines)
		call deletebufline(a:b, l + i, l + n - 1)
	endif
	return l
endfunc

function s:SetCwd(b, path)
	if has_key(s:scratch, a:b)
		let s:cwd[a:b] = s:Path(a:path)
	endif
endfunc

function s:Diff(p)
	call map(a:p, {_, p -> s:Path(p)})
	let w = filter(range(1, winnr('$')), {_, i ->
		\ index(a:p, s:Path(bufname(winbufnr(i)))) != -1})
	if len(w) < 2
		let w = []
	endif
	for i in range(1, winnr('$'))
		let on = index(w, i) != -1
		call setwinvar(i, '&diff', on)
		call setwinvar(i, '&scrollbind', on)
	endfor
endfunc

function s:BufNr(b)
	let b = str2nr(a:b)
	return b != 0 ? b : bufnr()
endfunc

function s:CtrlRecv(ch, data)
	let len = strridx(a:data, "\x1e")
	let len += len == -1 ? 0 : len(s:ctrlrx)
	let s:ctrlrx .= a:data
	if len == -1
		return
	endif
	let msgs = strpart(s:ctrlrx, 0, len)
	let s:ctrlrx = strpart(s:ctrlrx, len + 1)
	let msgs = map(split(msgs, "\x1e", 1), 'split(v:val, "\x1f", 1)')
	for msg in msgs
		if len(msg) < 2
			continue
		endif
		let [cid, cmd, args] = [msg[0], msg[1], msg[2:]]
		let resp = ["resp:" . cmd]
		if cmd == 'port' && len(args) > 0
			let $ACMEVIMPORT = args[0]
		elseif cmd == 'edit' && len(args) > 0
			call s:Edit(args, cid, 'edit')
			let resp = []
		elseif cmd == 'open' && len(args) > 0
			call s:FileOpen(args[0], len(args) > 1 ? args[1] : '')
		elseif cmd == 'clear'
			for b in args
				call s:Clear(s:BufNr(b))
			endfor
		elseif cmd == 'close'
			for id in len(args) > 0 ? args : [win_getid()]
				let w = win_id2win(str2nr(id))
				if w != 0
					exe w.'close'
				endif
			endfor
		elseif cmd == 'checktime'
			checktime
			call s:ReloadDirs()
		elseif cmd == 'scratch' && len(args) > 2
			call s:ScratchExec(args[2:], args[0], '', args[1])
		elseif cmd == 'term' && len(args) > 0
			call call('s:Term', args)
		elseif cmd == 'bufinfo'
			let resp += s:BufInfo()
		elseif cmd == 'save'
			silent! wall
		elseif cmd == 'change' && len(args) > 2
			call add(resp, s:Change(s:BufNr(args[0]),
				\ str2nr(args[1]), str2nr(args[2]), args[3:]))
		elseif cmd == 'cwd'
			if len(args) > 1
				call s:SetCwd(s:BufNr(args[0]), args[1])
			else
				call add(resp, s:Dir())
			endif
		elseif cmd == 'diff' && len(args) > 0
			call s:Edit(args, cid, 'diff')
			call s:Diff(args)
			let resp = []
		elseif cmd == 'plumb' && len(args) > 1
			call s:Open(args[1], 0, [args[0]], 0)
		endif
		if resp != []
			call s:CtrlSend([cid] + resp)
		endif
	endfor
endfunc

function s:CtrlSend(msg)
	call ch_sendraw(s:ctrl, join(a:msg, "\x1f") . "\x1e")
endfunc

function s:BufWinLeave()
	let b = str2nr(expand('<abuf>'))
	call s:Kill(b)
	if getbufvar(b, '&modified')
		call win_execute(bufwinid(b), 'silent! write')
	endif
	if has_key(s:editcids, b)
		for cid in remove(s:editcids, b)
			let s:editbufs[cid] -= 1
			if s:editbufs[cid] <= 0
				let cmd = remove(s:editcmds, cid)
				call remove(s:editbufs, cid)
				call s:CtrlSend([cid, 'resp:'.cmd])
			endif
		endfor
		call timer_start(0, {_ -> execute('silent! bdelete '.b)})
	endif
	if term_getstatus(b) != ''
		if s:lastreceiver == b
			let s:lastreceiver = 0
		endif
		call timer_start(0, {_ -> execute('silent! bdelete! '.b)})
	endif
endfunc

function s:TerminalOpen()
	nnoremap <buffer> <silent> <LeftRelease>
		\ :call <SID>TermLeftRelease()<CR>
endfunc

function s:WinClosed(w)
	if has_key(s:minimized, a:w)
		call remove(s:minimized, a:w)
	endif
	let col = s:WinCol(a:w)
	call remove(col, index(col, a:w))
	call timer_start(0, {_ -> s:Layout(col)})
endfunc

function s:WinNew(w)
	let col = s:WinCol(a:w)
	call timer_start(0, {_ -> s:Layout(col)})
endfunc

augroup acme_vim
au!
au BufEnter * call s:ListDir()
au BufWinLeave * call s:BufWinLeave()
au FocusGained * call s:ReloadDirs()
au TerminalOpen * call s:TerminalOpen()
au TextChanged,TextChangedI guide setl nomodified
au VimEnter * call s:Startup()
au VimResized * call s:ReloadDirs(0)
au WinResized * call s:ReloadDirs(0)
au WinClosed * call s:WinClosed(str2nr(expand("<amatch>")))
au WinNew * call s:WinNew(win_getid())
augroup END

if exists("s:ctrlexe")
	finish
endif

set completefunc=s:InsComplete

let &statusline = '%{AcmeStatusBox()}%<%{%AcmeStatusName()%}' .
	\ '%{%AcmeStatusFlags()%}%{AcmeStatusJobs()}' .
	\ '%=%{%AcmeStatusRuler()%}%{%AcmeStatusWin()%}'

let s:avimdir = expand('<sfile>:p:h:h')
let s:ctrlexe = exepath(s:avimdir.'/bin/avim')
let s:ctrlrx = ''
let s:cwd = {}
let s:dirwidth = {}
let s:editbufs = {}
let s:editcids = {}
let s:editcmds = {}
let s:escterms = []
let s:jobs = []
let s:lastreceiver = 0
let s:minimized = {}
let s:receivers = {}
let s:scratch = {}
let s:tops = 1

if s:ctrlexe != ''
	let s:ctrl = job_start([s:ctrlexe], {
		\ 'callback': 's:CtrlRecv',
		\ 'err_io': 'null',
		\ 'mode': 'raw',
	\ })
	let $EDITOR = s:ctrlexe
endif
