# Included first by every Makefile. The recipes need a Unix shell. On Windows,
# make looks for sh.exe on the PATH, and without one it runs them in cmd.exe,
# which fails with errors that don't say why. $(SHELL) is then a bare "sh.exe",
# and a path when a shell was found.
define no_sh


make found no Unix shell (sh.exe) on the PATH, and cmd.exe can't run this
Makefile. Run make in an MSYS2 shell, or from PowerShell through MSYS2 (it is
in C:\tools\msys64 when Chocolatey installed it):

  & "C:\msys64\msys2_shell.cmd" -defterm -no-start -here -msys -c "make $(MAKECMDGOALS) $(MAKEOVERRIDES)"

See "Building on Windows" in the README.md at the top of the repository

endef
ifeq ($(SHELL),sh.exe)
$(error $(no_sh))
endif
