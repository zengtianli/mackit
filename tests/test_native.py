
import json,os,re,subprocess,tempfile,tomllib,unittest,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
class NativeTests(unittest.TestCase):
 def test_numbering_through_actual_visual_mapping(self):
  with tempfile.TemporaryDirectory() as t:
   out=Path(t)/"result.json";script=Path(t)/"test.lua"
   script.write_text("""
vim.api.nvim_buf_set_lines(0,0,-1,false,{"alpha","beta","gamma"})
vim.api.nvim_win_set_cursor(0,{1,0})
local keys=vim.api.nvim_replace_termcodes("Vj<Space>nl",true,false,true)
vim.api.nvim_feedkeys(keys,"xt",false)
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(0,0,-1,false),{"01_alpha","02_beta","gamma"}))
assert(vim.fn.maparg("sh","n"):find("leftabove"))
assert(vim.fn.maparg(" nl","x"):find("actions.text"))
vim.fn.writefile({"ok"},"""+json.dumps(str(out))+""")
vim.cmd("qa!")
""")
   env=dict(os.environ,MACKIT_NO_PLUGINS="1",MACKIT_PROFILE="tianli")
   p=subprocess.run(["nvim","--headless","-u",str(ROOT/"components/nvim/init.lua"),"-l",str(script)],env=env,text=True,capture_output=True,timeout=20)
   self.assertTrue(out.exists(),p.stdout+p.stderr)
 def test_native_syntax(self):
  for p in (ROOT/"components/hammerspoon").rglob("*.lua"):
   r=subprocess.run(["luac","-p",str(p)],capture_output=True,text=True);self.assertEqual(r.returncode,0,r.stderr)
 def test_shell_installed_under_another_home(self):
  with tempfile.TemporaryDirectory() as t:
   home=Path(t)
   subprocess.run([str(ROOT/"bin/mackit"),"--home",t,"apply","--components","zsh"],check=True,capture_output=True)
   env={"HOME":t,"ZDOTDIR":t,"MACKIT_PROFILE":"developer","PATH":os.environ["PATH"],"TERM":"xterm-256color","LANG":"en_US.UTF-8"}
   r=subprocess.run(["zsh","-ic",'bindkey "^P"; bindkey "^A"; config nvim-keys --print'],env=env,text=True,capture_output=True,timeout=20)
   self.assertEqual(r.returncode,0,r.stderr)
   self.assertIn("_mackit_file",r.stdout)
   self.assertIn("beginning-of-line",r.stdout)
   self.assertIn("components/nvim/lua/config/keymaps.lua",r.stdout)
   self.assertNotIn("no such file",r.stderr)
 def test_noninteractive_shell_gets_environment_only(self):
  # A coding agent's shell snapshot, a script or a launchd job sources ~/.zshrc without being interactive:
  # it gets PATH, editor and the private environment, and none of the aliases, widgets or interactive options.
  with tempfile.TemporaryDirectory() as t:
   subprocess.run([str(ROOT/"bin/mackit"),"--home",t,"apply","--components","zsh"],check=True,capture_output=True)
   config=Path(t)/".config/mackit";config.mkdir(parents=True,exist_ok=True)
   (config/"environment.zsh").write_text("export MACKIT_TEST_ENV=seen\n")
   (config/"local.zsh").write_text("alias ps=echo\n")
   env={"HOME":t,"ZDOTDIR":t,"MACKIT_PROFILE":"developer","PATH":"/usr/bin:/bin","TERM":"xterm-256color","LANG":"en_US.UTF-8"}
   probe='source ~/.zshrc; print -r -- "$MACKIT_TEST_ENV|${+aliases[ps]}|${+aliases[ll]}|${+functions[_mackit_file]}|$EDITOR|$path[1]"; setopt'
   r=subprocess.run(["zsh","-c",probe],env=env,text=True,capture_output=True,timeout=20)
   self.assertEqual(r.returncode,0,r.stderr)
   first,_,options=r.stdout.partition("\n")
   self.assertEqual(first,f"seen|0|0|0|nvim|{t}/.local/bin")
   for option in ("autocd","sharehistory","noclobber","extendedglob"):self.assertNotIn(option,options)
   # The same home, interactive: the private alias and the widgets are there.
   r=subprocess.run(["zsh","-ic",'print -r -- "$MACKIT_TEST_ENV|${+aliases[ps]}|${+functions[_mackit_file]}"'],env=env,text=True,capture_output=True,timeout=20)
   self.assertIn("seen|1|1",r.stdout,r.stderr)
 def karabiner_manipulators(self):
  data=json.loads((ROOT/"components/karabiner/karabiner.json").read_text())
  return [m for p in data["profiles"] for r in p["complex_modifications"]["rules"] if r.get("enabled",True) for m in r["manipulators"]]
 def test_right_option_has_only_one_owner(self):
  # Karabiner owns Right Option → Hyper and every other key; Hammerspoon listens to none.
  self.assertEqual(sum(m.get("from",{}).get("key_code")=="right_option" for m in self.karabiner_manipulators()),1)
  for p in (ROOT/"components/hammerspoon").rglob("*.lua"):
   for listener in ("hs.hotkey.bind","hs.hotkey.new","hs.eventtap.new"):self.assertNotIn(listener,p.read_text(),p)
 def test_shift_tap_keeps_shift_for_clicks_and_switches_with_the_system_shortcut(self):
  # A lazy Shift never reaches a click from a pointer Karabiner does not grab. select_input_source is unreliable
  # for input modes (Karabiner's own note on CJKV), so ABC → Pinyin sends Control-Space instead.
  taps=[m for m in self.karabiner_manipulators() if m.get("from",{}).get("key_code") in ("left_shift","right_shift")]
  self.assertEqual(len(taps),4)
  for m in taps:
   self.assertEqual(m["to"],[{"key_code":m["from"]["key_code"]}],m)
   from_abc="input_source_id" in m["conditions"][0]["input_sources"][0]
   expected={"key_code":"spacebar","modifiers":["left_control"]} if from_abc else {"select_input_source":{"input_source_id":"^com\\.apple\\.keylayout\\.ABC$"}}
   self.assertEqual(m["to_if_alone"],[expected],m)
 def karabiner_commands(self):
  # Anything that starts a program, at any depth of a manipulator: a shell_command, or software_function's open_application.
  def walk(value):
   if isinstance(value,dict):
    for k,v in value.items():
     if k in ("shell_command","open_application"):yield v
     else:yield from walk(v)
   elif isinstance(value,list):
    for v in value:yield from walk(v)
  return [(m,c) for m in self.karabiner_manipulators() for c in walk(m)]
 def action_hotkeys(self):
  # The skhd bindings that run an action script or a plain command, by key.
  rows=json.loads((ROOT/"components/yabai/config/skhd/hotkeys.json").read_text())
  return {h["key"]:h["command"] for h in rows if "command" in h}
 ACTIONS="$HOME/.config/yabai/scripts/actions/"
 def test_karabiner_only_remaps_and_skhd_runs_the_actions(self):
  # Karabiner maps keys to keys (2026-10-06). Anything that runs a program is an skhd binding, so no rule carries a shell_command
  # and the keys still work with Hammerspoon closed.
  self.assertEqual(self.karabiner_commands(),[])
  keys=self.action_hotkeys()
  expected={"cmd+ctrl+shift+t":"finder-terminal.sh","cmd+ctrl+shift+r":"finder-reveal-original.sh","cmd+ctrl+shift+s":"share.sh","cmd+ctrl+shift+;":"music.sh toggle","cmd+ctrl+shift+'":"music.sh next",
   "cmd+ctrl+alt+l":"local.sh lid-sleep","cmd+ctrl+alt+b":"local.sh brew-maintain","cmd+ctrl+alt+p":"local.sh smart-push","cmd+ctrl+shift+c":"local.sh shrink",
   "cmd+ctrl+shift+y":"yabai-service.sh","cmd+ctrl+shift+m":"mouse-follows-focus.sh","cmd+shift+v":"code-fence-paste.sh"}
  for key,command in expected.items():self.assertEqual(keys.get(key),self.ACTIONS+command,key)
  self.assertEqual(keys.get("cmd+alt+,"),"/usr/bin/open -b com.apple.systempreferences")
  for key,command in keys.items():
   self.assertNotIn("Hammerspoon",command,key)
   # No machine-specific path in the public file: a personal script is reached only through local.sh and the user's own ~/.config/mackit/bin.
   self.assertNotIn("/Users/",command,key);self.assertNotIn("~/Dev",command,key);self.assertNotIn(".config/mackit/bin",command,key)
   if command.startswith(self.ACTIONS):
    script=ROOT/"components/yabai/scripts/actions"/command[len(self.ACTIONS):].split()[0]
    self.assertTrue(os.access(script,os.X_OK),script)
  self.assertEqual({c.split()[-1] for c in keys.values() if "/local.sh " in c},{"lid-sleep","brew-maintain","smart-push","shrink"})
  self.assertIn('x="$HOME/.config/mackit/bin/$1"',(ROOT/"components/yabai/scripts/actions/local.sh").read_text())
 def test_every_action_script_reports_with_a_system_notification(self):
  # One kind of feedback for every action key: a macOS notification. Opening System Settings shows itself, and a personal script notifies on its own.
  for p in (ROOT/"components/yabai/scripts/actions").glob("*.sh"):
   if p.name!="local.sh":self.assertIn("display notification",p.read_text(),p)
  # Hyper+P is a plain mapping to the media key; a notification would need a program, which Karabiner no longer runs.
  [p]=[m for m in self.karabiner_manipulators() if any("consumer_key_code" in to for to in m.get("to",[]))]
  self.assertEqual(p["to"],[{"consumer_key_code":"play_or_pause"}])
 def test_code_fence_paste_writes_the_clipboard_before_it_pastes(self):
  # Shift-Command-V: one script rewrites the clipboard and then sends Command-V itself. A timed paste from Karabiner lost the race on a busy Mac.
  self.assertEqual([m for m in self.karabiner_manipulators() if m.get("from",{}).get("key_code")=="v"],[])
  script=(ROOT/"components/yabai/scripts/actions/code-fence-paste.sh").read_text()
  paste=script.index('keystroke("v", {using: "command down"})')
  self.assertLess(script.index("| /usr/bin/pbcopy"),paste)
  # skhd fires while Shift and Command are still down: a Command-V sent then arrives as Shift-Command-V and lands on this binding again.
  self.assertLess(script.index("$.NSEvent.modifierFlags & held"),paste)
  # Held keys or a second press must not wrap the text twice.
  self.assertIn("mackit-code-fence.lock",script)
 def stubbed_action(self,folder,name,stubs):
  # Run a copy of an action script against stand-ins: never the real clipboard, yabai, notifications or keystrokes.
  folder=Path(folder);text=(ROOT/"components/yabai/scripts/actions"/name).read_text().replace("/opt/homebrew/bin:/usr/local/bin:",str(folder)+":")
  for stub,body in stubs.items():
   (folder/stub).write_text("#!/bin/bash\n"+body+"\n");(folder/stub).chmod(0o755)
   text=text.replace("/usr/bin/"+stub,str(folder/stub))
  for real in ("/usr/bin/osascript","/usr/bin/pbcopy","/usr/bin/pbpaste","/usr/bin/pgrep"):self.assertNotIn(real,text)
  (folder/name).write_text(text)
  return subprocess.Popen(["/bin/bash",str(folder/name)],env={"PATH":"/usr/bin:/bin","TMPDIR":str(folder),"D":str(folder)},text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 def test_code_fence_paste_keeps_what_was_copied_meanwhile(self):
  # The keystroke stand-in records what was pasted; the next copy happens right after it, inside the one-second wait.
  for copied,expected in ((None,"old text\n"),("new text","new text")):
   with tempfile.TemporaryDirectory() as t:
    board=Path(t)/"board";board.write_text("old text\n")
    copy="" if copied is None else f'printf %s "{copied}" >"$D/board"'
    p=self.stubbed_action(t,"code-fence-paste.sh",{"pbpaste":'cat "$D/board"',"pbcopy":'cat >"$D/board"',
     "osascript":'[ "$1" = -l ] || exit 0\ncat >/dev/null; cat "$D/board" >"$D/pasted"; '+copy})
    _,err=p.communicate(timeout=20)
    self.assertEqual((Path(t)/"pasted").read_text(),"```\nold text\n\n```",err)
    self.assertEqual(board.read_text(),expected)
 def test_yabai_keys_report_what_really_happened(self):
  notice='printf "%s\\n" "$2"'
  def said(name,yabai,state):
   with tempfile.TemporaryDirectory() as t:
    if state is not None:(Path(t)/"state").write_text(state)
    out,_=self.stubbed_action(t,name,{"yabai":yabai,"pgrep":'[ -e "$D/state" ]',"osascript":notice}).communicate(timeout=20)
    return out
  for name in ("mouse-follows-focus.sh","yabai-service.sh"):
   for state in (None,"off"):self.assertNotRegex(said(name,"exit 1",state),"已开|已关|已启动|已停止")
  # The service command returns success but the process never comes up.
  self.assertIn("没能启动",said("yabai-service.sh","exit 0",None))
  service='case "$1" in --start-service) touch "$D/state";; *) rm "$D/state";; esac'
  self.assertIn("yabai 已启动",said("yabai-service.sh",service,None));self.assertIn("yabai 已停止",said("yabai-service.sh",service,""))
  focus='[ -z "$4" ] && exec cat "$D/state"; printf %s "$4" >"$D/state"'
  self.assertIn("已开",said("mouse-follows-focus.sh",focus,"off"));self.assertIn("已关",said("mouse-follows-focus.sh",focus,"on"))
 def test_yazi_keys_pass_files_the_way_yazi_fills_them(self):
  # Yazi 26 fills %s; $1 and $@ are empty there, so a key written with them runs on no file at all.
  runs=[k["run"] for k in tomllib.loads((ROOT/"components/yazi/keymap.toml").read_text())["mgr"]["prepend_keymap"] if str(k["run"]).startswith("shell ")]
  for run in runs:self.assertNotRegex(run,r"\$[@*0-9]|\$\{[@*0-9]",run)
  self.assertEqual(sum("files.sh" in r for r in runs),5)
  for run in runs:
   if "files.sh" in run or "mackit action" in run:self.assertIn(" %s\"",run)
  self.assertTrue(os.access(ROOT/"components/yazi/scripts/files.sh",os.X_OK))
 def test_yazi_file_actions_never_replace_a_file(self):
  with tempfile.TemporaryDirectory() as t,tempfile.TemporaryDirectory() as tools:
   here=Path(t).resolve()
   for name,body in {"markitdown":'[ -z "$FAIL" ] || exit 1\nprintf "md:"; cat "$1"',"pandoc":'[ "$2" = -o ] && { printf "doc:"; cat "$1"; } >"$3"'}.items():
    (Path(tools)/name).write_text("#!/bin/bash\n"+body+"\n");(Path(tools)/name).chmod(0o755)
   def act(*args,**env):
    return subprocess.run([str(ROOT/"components/yazi/scripts/files.sh"),*map(str,args)],cwd=here,env={"PATH":tools+":/usr/bin:/bin",**env},text=True,capture_output=True,timeout=20)
   page=here/"a b.html";page.write_text("page");note=here/"note.md";note.write_text("mine")
   self.assertEqual(act("md",page).returncode,0);self.assertEqual((here/"a b.md").read_text(),"md:page")
   (here/"a b.md").write_text("edited")
   self.assertEqual(act("md",page).returncode,0)
   self.assertEqual((here/"a b.md").read_text(),"edited");self.assertEqual((here/"a b 2.md").read_text(),"md:page")
   self.assertEqual(act("docx",page,note).returncode,0)
   self.assertEqual((here/"a b.docx").read_text(),"doc:page");self.assertEqual((here/"note.docx").read_text(),"doc:mine")
   before=sorted(p.name for p in here.iterdir())
   self.assertNotEqual(act("md",note).returncode,0);self.assertNotEqual(act("md").returncode,0);self.assertNotEqual(act("md",page,FAIL="1").returncode,0)
   self.assertEqual(note.read_text(),"mine");self.assertEqual(sorted(p.name for p in here.iterdir()),before)
   self.assertEqual(act("zip",note,page).returncode,0);self.assertEqual(act("zip",note).returncode,0)
   self.assertEqual(set(zipfile.ZipFile(here/"note.zip").namelist()),{"note.md","a b.html"});self.assertTrue((here/"note 2.zip").exists())
   self.assertEqual(act("unzip",here/"note.zip").returncode,0);self.assertEqual((here/"note/note.md").read_text(),"mine")
   (here/"note/note.md").write_text("edited")
   self.assertEqual(act("unzip",here/"note.zip").returncode,0);self.assertEqual((here/"note/note.md").read_text(),"edited")
   self.assertEqual((here/"note 2/note.md").read_text(),"mine")
   self.assertEqual([p.name for p in here.iterdir() if p.name.startswith(".")],[])
 def zsh(self,home,code,cwd=None):
  env={"HOME":str(home),"PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","GIT_CONFIG_GLOBAL":"/dev/null",
   **{f"GIT_{who}_{what}":"t@example.com" for who in ("AUTHOR","COMMITTER") for what in ("NAME","EMAIL")}}
  return subprocess.run(["zsh","-f","-c",code],cwd=cwd or home,env=env,text=True,capture_output=True,timeout=60)
 def test_project_init_leaves_existing_work_alone(self):
  source='source "'+str(ROOT/"components/zsh/functions/development.zsh")+'"; lsmart() { :; }; project_init '
  with tempfile.TemporaryDirectory() as t:
   here=Path(t);(here/"README.md").write_text("outer");(here/"foo").write_text("a file")
   app=here/"app";app.mkdir();(app/"main.py").write_text("work")
   for args in ("app python","foo"):self.assertNotEqual(self.zsh(here,source+args).returncode,0,args)
   self.assertEqual([p.name for p in app.iterdir()],["main.py"]);self.assertEqual((app/"main.py").read_text(),"work")
   locked=here/"locked";locked.mkdir();locked.chmod(0o500)
   self.assertNotEqual(self.zsh(here,source+"locked/new").returncode,0)
   self.assertEqual((here/"README.md").read_text(),"outer");self.assertFalse((here/".git").exists())
   (here/"empty").mkdir()
   for name in ("fresh","empty"):
    self.assertEqual(self.zsh(here,source+name+" python").returncode,0)
    self.assertEqual((here/name/"README.md").read_text(),f"# {name}\n");self.assertTrue((here/name/"main.py").exists())
 def test_zsh_history_longer_than_50000_survives(self):
  with tempfile.TemporaryDirectory() as t:
   history=Path(t)/".zsh_history";history.write_text("".join(f"cmd {i}\n" for i in range(60000)))
   (Path(t)/".zshrc").write_text('source "'+str(ROOT/"components/zsh/options.zsh")+'"\n')
   # zsh keeps history only when interactive.
   r=subprocess.run(["zsh","-ic","fc -R; fc -W"],cwd=t,env={"HOME":t,"PATH":"/usr/bin:/bin","TERM":"xterm-256color"},text=True,capture_output=True,timeout=60)
   lines=history.read_text(errors="replace").splitlines()
   self.assertEqual(len(lines),60000,r.stderr);self.assertTrue(lines[0].endswith("cmd 0"))
if __name__=="__main__":unittest.main()
