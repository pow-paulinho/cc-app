#!/usr/bin/env perl
# The rules of tools/guards/no-typing/check.sh, which hands this the files to read (CC-8).
#
#   perl rules.pl --root <repository root> --view <terminal view path>
#                 [--allow <path>=<rule>]... [--cc-method <path>=<method>]... -- <file>...
#
# It prints one finding a line, "path:line: rule: why", then the line itself, and exits
# 0 whether or not it found any: check.sh decides. It reads text, not Swift or
# TypeScript: a method name built at run time from pieces names nothing here.
use strict;
use warnings;

my ($root, $view, @allow, @cc_methods, @files);
while (@ARGV) {
  my $arg = shift @ARGV;
  if ($arg eq '--root') { $root = shift @ARGV }
  elsif ($arg eq '--view') { $view = shift @ARGV }
  elsif ($arg eq '--allow') { push @allow, [split /=/, shift(@ARGV), 2] }
  elsif ($arg eq '--cc-method') { push @cc_methods, [split /=/, shift(@ARGV), 2] }
  elsif ($arg eq '--') { @files = @ARGV; last }
  else { die "rules.pl: unknown argument $arg\n" }
}
die "rules.pl: --root and --view are required\n" unless defined $root && defined $view;

# A name counts when no letter, digit or underscore touches it on either side.
my $B = qr/(?<![A-Za-z0-9_])/;
my $A = qr/(?![A-Za-z0-9_])/;

# One balanced group of brackets, braces or parentheses, for the params of a request.
my $BAL = qr/(?<bal>[\{\[\(](?:[^\{\}\[\]\(\)]++|(?&bal))*+[\}\]\)])/;

# Rules that a name alone breaks, wherever it is, comments included.
my @names = (
  # herdr-core's input methods, from `hc schema` of hc 0.1.23 (herdr-core-0.1.23.tsv).
  ['hc-send', qr/${B}terminal\.send${A}/,
    "herdr-core's terminal.send pastes text into a session and presses Enter"],
  ['hc-keys', qr/${B}terminal\.keys${A}/, "herdr-core's terminal.keys presses keys in a session"],
  ['hc-interrupt', qr/${B}terminal\.interrupt${A}/, "herdr-core's terminal.interrupt presses a session's stop key"],
  ['hc-exec', qr/${B}machine\.exec${A}/, "herdr-core's machine.exec runs a program for the caller"],
  ['hc-hello-core', qr/${B}(?:calls_you|callsYou|CoreInfo)${A}/,
    "names what herdr-core's hello carries when another core dials in, whose terminals then hear from these"],
  # The Herdr app's own commands that type into a terminal.
  ['herdr-paste', qr/${B}terminal\.paste${A}/, "the Herdr app's terminal.paste pastes into a terminal"],
  ['herdr-send-key', qr/${B}terminal\.send_key${A}/, "the Herdr app's terminal.send_key presses a key in a terminal"],
  # The system's ways to type into another program.
  ['cgevent', qr/${B}(?:CGEventPost[A-Za-z]*|CGEventTapPostEvent|CGEventCreateKeyboardEvent|CGEventKeyboardSetUnicodeString|keyboardSetUnicodeString|keyboardEventSource|AXUIElementPostKeyboardEvent|IOHIDPostEvent|postToPid|postToPSN)${A}/,
    'makes or posts keyboard events, which reach whatever program has the focus'],
  ['cgevent', qr/\.post\s*\(\s*tap\s*:/, 'posts a CGEvent, which reaches whatever program has the focus'],
  ['applescript', qr/${B}(?:NSAppleScript|OSAScript|NSUserAppleScriptTask)${A}/, 'runs AppleScript, which can type into any app'],
  ['osascript', qr/${B}osascript${A}/, 'runs AppleScript, which can type into any app'],
  ['osascript', qr/System Events/, 'drives System Events, which types into any app'],
  ['osascript', qr/${B}keystroke\s+(?:["'\\]|return${A}|tab${A}|space${A})/, "AppleScript's keystroke types into the app in front"],
  ['osascript', qr/${B}key code\s+\d/, "AppleScript's key code presses a key in the app in front"],
  ['tiocsti', qr/${B}TIOCSTI${A}/, "TIOCSTI pushes characters into a terminal's input"],
  # Terminal multiplexers' ways to type into a pane or window.
  ['tmux', qr/(?<![A-Za-z0-9_-])(?:send-keys|send-key|paste-buffer|pasteb)(?![A-Za-z0-9_-])/,
    "tmux's send-keys and paste-buffer type into a pane"],
  ['tmux', qr/${B}tmux${A}[^\n]*?(?<![A-Za-z0-9_-])send(?![A-Za-z0-9_])/, "tmux's send-keys types into a pane"],
  ['screen', qr/(?<![A-Za-z0-9_-])-X["']?(?:\s*,\s*|\s+)["']?(?:stuff|paste|eval)${A}/,
    "screen's stuff and paste type into a window"],
  # A viewer's own replies are input too, sent as their own frames.
  ['input-frames', qr/${B}(?:automatic_input|AUTOMATIC_INPUT|automaticInput)${A}/,
    "sends herdr-core input frames, which only the terminal view may send"],
);

# Inside the terminal view, a key event the view builds itself would reach the session
# as if the person had pressed it.
my @view_names = (
  ['view-synthesized-keys', qr/(?:${B}NSEvent\s*\.\s*keyEvent|\.keyEvent\s*\(|${B}postEvent\s*\(|${B}sendEvent\s*\()/,
    'the terminal view sends only what the person pressed, and builds no key events of its own'],
  # CC-61: SwiftTerm's ways to hand the session bytes, which only SwiftTerm calls, for the
  # person: the view calls none of them itself.
  ['view-input', qr/${B}send(?:Response|UserInput|MouseEvent|MotionEvent|Motion|HostMouse|Button[A-Za-z]*|Key[A-Za-z]*)\s*\(/,
    "sends bytes of the view's own to the session: only SwiftTerm sends, for the person"],
  ['view-input', qr/${B}(?:paste|pasteText|pastePrimarySelection)\s*\(/,
    "pastes on the view's own: only the person pastes, through SwiftTerm's own paste"],
  ['view-input', qr/${B}(?:insertText|doCommand)\s*\(/,
    "types text or presses a key on the view's own: only the person's keys reach SwiftTerm"],
  ['view-input', qr/${B}(?:write|pwrite|writev)\s*\(|${B}FileHandle\s*\(\s*fileDescriptor/,
    "writes to a file descriptor, which may be the session's terminal"],
  # A session reads the clipboard with OSC 52, which herdr-core 0.1.23 hands the viewer that
  # types, and sends the session the viewer's answer.
  ['view-clipboard', qr/${B}LocalProcessTerminalView${A}/,
    "SwiftTerm's LocalProcessTerminalView answers a session's clipboard read (OSC 52) with the person's clipboard, and opens its links in the browser: the view hosts a TerminalView of its own"],
  ['view-clipboard', qr/${B}(?:NSPasteboard|UIPasteboard)${A}/,
    "reads or writes the person's clipboard: only SwiftTerm's own copy and paste do, for the person"],
  ['view-clipboard', qr/${B}(?:clipboardReadRequest|kittyClipboard[A-Za-z]*)${A}/,
    "answers a session's clipboard read: the session would read the person's clipboard without a paste"],
  ['view-program', qr/${B}(?:Process|NSTask)\s*\(\s*\)|${B}(?:posix_spawnp?|fork|forkpty|vfork|execv[pe]?|execl[pe]?|system|popen)\s*\(/,
    "starts a program of its own: the view runs only the attach the core named"],
);

# CC-61: the view's one send is SwiftTerm's own callback, which passes on, unchanged, the bytes
# SwiftTerm hands it: the person's keys and paste (the view reports no mouse), and the
# terminal's answers to the attach's own queries. Its one feed passes on to the screen what the
# attach wrote. A session's clipboard read gets nothing.
my $PASS_SEND = qr/func\s+send\s*\(\s*source\s*:\s*TerminalView\s*,\s*data\s*:\s*ArraySlice\s*<\s*UInt8\s*>\s*\)\s*\{\s*(?:self\s*\.\s*)?process\s*\.\s*send\s*\(\s*data\s*:\s*data\s*\)\s*\}/;
my $PASS_FEED = qr/func\s+dataReceived\s*\(\s*slice\s*:\s*ArraySlice\s*<\s*UInt8\s*>\s*\)\s*\{\s*(?:self\s*\.\s*)?[A-Za-z_][A-Za-z0-9_]*\s*\.\s*feed\s*\(\s*byteArray\s*:\s*slice\s*\)\s*\}/;
my $NIL_CLIPBOARD = qr/func\s+clipboardRead\s*\(\s*source\s*:\s*TerminalView\s*\)\s*->\s*Data\s*\?\s*\{\s*(?:return\s+)?nil\s*\}/;

# herdr-core's terminal.attach takes the viewer's size, and whether it only watches; CC's own
# method of that name takes only the terminal.
my $HERDR_ATTACH_PARAMS = qr/["']?(?:cols|rows|observe|history|display|caller|resize_notifications|resumed)["']?\s*[:=]/;

my %why_cli = (
  send => ['hc-send', "`hc send` pastes text into a session and presses Enter"],
  keys => ['hc-keys', "`hc keys` presses keys in a session"],
  interrupt => ['hc-interrupt', "`hc interrupt` presses a session's stop key"],
  exec => ['hc-exec', "`hc exec` runs a program for the caller"],
);

my @findings;

sub line_of {
  my ($text, $pos) = @_;
  return 1 + (substr($text, 0, $pos) =~ tr/\n//);
}

sub under {
  my ($file, $prefix) = @_;
  $prefix =~ s{/+$}{};
  return $file eq $prefix || index($file, "$prefix/") == 0;
}

# Whether guard.conf lists `file` as one that names CC's own method `method` (CC-61).
sub cc_method {
  my ($file, $method) = @_;
  for my $entry (@cc_methods) {
    return 1 if $entry->[1] eq $method && under($file, $entry->[0]);
  }
  return 0;
}

sub found {
  my ($file, $text, $pos, $rule, $why) = @_;
  return if ($rule eq 'input-frames' || $rule eq 'hc-attach') && under($file, $view);
  for my $entry (@allow) {
    return if $entry->[1] eq $rule && under($file, $entry->[0]);
  }
  my $line = line_of($text, $pos);
  my $start = rindex($text, "\n", $pos - 1) + 1;
  my $end = index($text, "\n", $pos);
  $end = length $text if $end < 0;
  my $source = substr($text, $start, $end - $start);
  $source =~ s/^\s+|\s+$//g;
  $source = substr($source, 0, 160) . '...' if length $source > 160;
  push @findings, [$file, $line, "$file:$line: $rule: $why\n    $source\n"];
}

# The params of the request whose method name ends at $end (or starts at $start): the
# group after `"method", "params": `, or before `, "method": "`. Undefined when the
# request is not written that way.
sub params_of {
  my ($text, $start, $end) = @_;
  my $after = substr($text, $end, 4000);
  return $1 if $after =~ /\A["']\s*[,;]?\s*["']?params["']?\s*[:=]\s*$BAL/s;
  my $from = $start > 4000 ? $start - 4000 : 0;
  my $before = substr($text, $from, $start - $from);
  return $1 if $before =~ /["']?params["']?\s*[:=]\s*$BAL\s*[,;]?\s*["']?method["']?\s*[:=]\s*["']\z/s;
  return undef;
}

# The words a command line gives after its subcommand: to the end of the line in a
# shell, or to the end of the array or call in code.
sub arguments_after {
  my ($text, $end, $array) = @_;
  my $rest = substr($text, $end, 4000);
  my $words = '';
  if ($array) {
    my $depth = 0;
    for my $char (split //, $rest) {
      if ($char =~ /[\[\(\{]/) { $depth++ }
      elsif ($char =~ /[\]\)\}]/) { last if $depth == 0; $depth-- }
      $words .= $char;
    }
  } else {
    $rest =~ s/\\\r?\n/ /g;
    ($words) = $rest =~ /\A([^\n;|&)`]*)/;
    $words //= '';
  }
  my @words = grep { length } map { my $w = $_; $w =~ s/^["']+|["']+$//g; $w } split /[\s,]+/, $words;
  return @words;
}

# `hc run`'s program, or undefined when it names none (the machine's shell).
sub run_program {
  my @words = @_;
  my %takes = map { $_ => 1 } qw(--name --cwd --on --label --parent --timeout);
  while (@words) {
    my $word = shift @words;
    if ($word eq '--') { return @words ? $words[0] : undef }
    if ($takes{$word}) { shift @words; next }
    next if $word =~ /^-/;
    return $word;
  }
  return undef;
}

# One use of an hc subcommand, in a shell line or an argument array.
sub cli_use {
  my ($file, $text, $pos, $end, $command, $array) = @_;
  if (my $refusal = $why_cli{$command}) {
    found($file, $text, $pos, @$refusal);
    return;
  }
  my @words = arguments_after($text, $end, $array);
  if ($command eq 'run') {
    my $program = run_program(@words);
    if (defined $program && $program !~ m{^/}) {
      found($file, $text, $pos, 'hc-run-template',
        "`hc run $program`: a program that is not an absolute path may be a template, whose task hc types into the session");
    }
  } elsif ($command eq 'attach') {
    unless (grep { $_ eq '--observe' } @words) {
      found($file, $text, $pos, 'hc-attach', '`hc attach` sends what is typed in its terminal to the session: only the terminal view may run it');
    }
  }
}

for my $file (@files) {
  my $path = "$root/$file";
  if (-d $path) {
    found($file, '', 0, 'applescript', 'a compiled AppleScript bundle, which can type into any app');
    next;
  }
  open my $fh, '<:raw', $path or die "rules.pl: cannot read $file: $!\n";
  local $/;
  my $text = <$fh>;
  close $fh;
  $text //= '';

  if ($file =~ /\.(?:scpt|scptd|applescript)$/) {
    found($file, $text, 0, 'applescript', 'an AppleScript file, which can type into any app');
  }

  for my $rule (@names) {
    my ($name, $pattern, $why) = @$rule;
    while ($text =~ /$pattern/g) {
      found($file, $text, $-[0], $name, $why);
    }
  }
  if (under($file, $view)) {
    for my $rule (@view_names) {
      my ($name, $pattern, $why) = @$rule;
      while ($text =~ /$pattern/g) {
        found($file, $text, $-[0], $name, $why);
      }
    }
    # CC-61: every send, feed and clipboard answer of the view is one of the three it may write.
    my @kept;
    while ($text =~ /$PASS_SEND|$PASS_FEED|$NIL_CLIPBOARD/g) {
      push @kept, [$-[0], $+[0]];
    }
    my $kept = sub {
      my ($at) = @_;
      return scalar grep { $at >= $_->[0] && $at < $_->[1] } @kept;
    };
    while ($text =~ /${B}send\s*\(\s*(?!\))/g) {
      next if $kept->($-[0]);
      found($file, $text, $-[0], 'view-input',
        "sends bytes of the view's own: its one send passes on, unchanged, what SwiftTerm hands it for the person, func send(source: TerminalView, data: ArraySlice<UInt8>) { process.send(data: data) }");
    }
    while ($text =~ /${B}(?:feed|feedPreservingSelection)\s*\(/g) {
      next if $kept->($-[0]);
      found($file, $text, $-[0], 'view-input',
        "feeds the terminal bytes of the view's own, whose answers would reach the session: its one feed passes on what the attach wrote, func dataReceived(slice: ArraySlice<UInt8>) { ....feed(byteArray: slice) }");
    }
    while ($text =~ /${B}clipboardRead${A}/g) {
      next if $kept->($-[0]);
      found($file, $text, $-[0], 'view-clipboard',
        "answers a session's clipboard read (OSC 52): the view's answer is nil, func clipboardRead(source: TerminalView) -> Data? { nil }");
    }
    while ($text =~ /${B}startProcess\s*$BAL/g) {
      my ($at, $group) = ($-[0], $+{bal});
      if ($group =~ /["']/) {
        found($file, $text, $at, 'view-program',
          "starts a program the view names itself: it runs only the program, argv, environment and folder the core named");
      }
    }
  }

  # terminal.run is refused unless its program is an absolute path or it names none:
  # hc looks a bare name up as a template, and types the template's task into the session.
  while ($text =~ /${B}terminal\.run${A}/g) {
    my ($start, $end) = ($-[0], $+[0]);
    my $params = params_of($text, $start, $end);
    if (!defined $params) {
      found($file, $text, $start, 'hc-run-template',
        "herdr-core's terminal.run, with params this guard cannot read: write them beside the method, with argv starting at an absolute path");
    } elsif ($params =~ /["']?argv["']?\s*[:=]\s*/g) {
      my $value = substr($params, pos($params));
      unless ($value =~ /\A\[\s*\]/ || $value =~ /\A\[\s*["']\//) {
        found($file, $text, $start, 'hc-run-template',
          "herdr-core's terminal.run with an argv that does not start at an absolute path: hc may take it for a template and type its task");
      }
    }
    pos($text) = $end;
  }

  # terminal.attach opens a stream that types, unless it only watches.
  while ($text =~ /${B}terminal\.attach${A}/g) {
    my ($start, $end) = ($-[0], $+[0]);
    my $params = params_of($text, $start, $end);
    # CC's own method of that name (CC-61), in a file guard.conf lists for it: its params, or
    # none beside the name. One written with herdr-core's params is herdr-core's.
    if (cc_method($file, 'terminal.attach') && !(defined $params && $params =~ $HERDR_ATTACH_PARAMS)) {
      pos($text) = $end;
      next;
    }
    unless (defined $params && $params =~ /["']?observe["']?\s*[:=]\s*true/) {
      found($file, $text, $start, 'input-frames',
        "herdr-core's terminal.attach without observe: true carries input frames, which only the terminal view may send");
    }
    pos($text) = $end;
  }

  # hello with core: another core dialing in.
  while ($text =~ /(["'])hello\1/g) {
    my ($start, $end, $next) = ($-[0] + 1, $+[0] - 1, $+[0]);
    my $params = params_of($text, $start, $end);
    if (defined $params && $params =~ /(?:\A|[\{\[\(,\s])["']?core["']?\s*[:=]/) {
      found($file, $text, $start, 'hc-hello-core',
        "herdr-core's hello with core: the caller dials in as another core, whose terminals then hear from these");
    }
    pos($text) = $next;
  }
  while ($text =~ /${B}Hello[A-Za-z]*\s*\.?\s*Params\s*$BAL/g) {
    my ($start, $group) = ($-[0], $+{bal});
    if ($group =~ /(?<![A-Za-z0-9_.])core\s*:/) {
      found($file, $text, $start, 'hc-hello-core',
        "hello's params with core: the caller dials in as another core, whose terminals then hear from these");
    }
  }

  # hc's subcommands, after the hc executable in a shell line or an argument array.
  my %covered;
  while ($text =~ m{(?<![A-Za-z0-9_.\-])(?:[A-Za-z0-9_.~\$/\-]*/)?(?:hc|herdr-core)(["']?)(\s*,\s*|[ \t]+)(["']?)(send|keys|interrupt|exec|run|attach)(?![A-Za-z0-9_\-])}g) {
    my ($pos, $end, $command) = ($-[0], $+[0], $4);
    my $array = ($1 ne '' || $3 ne '' || $2 =~ /,/) ? 1 : 0;
    $end++ if $3 ne '' && substr($text, $end, 1) eq $3;
    $covered{$-[4]} = 1;
    cli_use($file, $text, $pos, $end, $command, $array);
  }
  # In a file that names the hc executable, a subcommand in quotes is one of its arguments.
  if ($text =~ m{(?<![A-Za-z0-9_.\-])["']hc["']|${B}herdr-core(?![A-Za-z0-9_.\-])|/hc["']|${B}HC_(?:SESSION|SOCKET|TERMINAL_SOCKET)${A}}) {
    while ($text =~ /(["'])(send|keys|interrupt|exec|run|attach)\1/g) {
      next if $covered{$-[2]};
      cli_use($file, $text, $-[0], $+[0], $2, 1);
    }
  }
}

my %seen;
print for grep { !$seen{$_}++ } map { $_->[2] } sort { $a->[0] cmp $b->[0] || $a->[1] <=> $b->[1] } @findings;
exit 0;
