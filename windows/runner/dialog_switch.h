#ifndef RUNNER_DIALOG_SWITCH_H_
#define RUNNER_DIALOG_SWITCH_H_

// Lets this program show the window in which other programs choose and save
// files, for the current user only (../dialog/dialog.cpp does the work inside
// those programs).
//
// Only for an installed copy, like SetDefault() in default.h. Programs run as
// administrator never look at a user's own choice; they keep Windows' dialog.
bool DialogIsOn();
bool SetDialog(bool on);

// After an update: what other programs load has to match this program.
void RefreshDialog();

// Run in a program of its own (--dialog-check): whether the dialogs that
// Windows hands out now are ours, and work.
bool CheckDialog();

#endif  // RUNNER_DIALOG_SWITCH_H_
