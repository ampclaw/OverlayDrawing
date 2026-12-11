# toolbar-window-controls Specification

## Purpose

Defines how the floating HUD toolbar's window controls behave, so closing, minimizing, and hiding the toolbar match what users expect from those controls.

## Requirements

### Requirement: Close button quits the application

The toolbar's close (✕) control SHALL terminate the application. It MUST NOT merely hide the toolbar while leaving the app running.

#### Scenario: Close control terminates the app
- **WHEN** the user clicks the toolbar's close (✕) control
- **THEN** the application quits, including its overlay, toolbar, and menu-bar status item

#### Scenario: Close works from any drawing state
- **WHEN** the user clicks the close (✕) control while drawing mode is on or off
- **THEN** the application still quits without requiring drawing mode to be turned off first

### Requirement: Hiding the toolbar remains available from the menu

Because the close control now quits, the menu-bar menu SHALL provide a Hide Toolbar action that hides the toolbar without quitting.

#### Scenario: Menu hides the toolbar
- **WHEN** the user chooses Hide Toolbar from the menu-bar menu
- **THEN** the toolbar is removed from view and the application keeps running

#### Scenario: Menu restores a hidden toolbar
- **WHEN** the toolbar has been hidden and the user chooses Show Toolbar
- **THEN** the toolbar reappears in its full, expanded form at its previous position

### Requirement: Minimize still collapses rather than quits

The minimize (—) control SHALL continue to collapse the toolbar to its title bar and expand it again on a second click. It MUST NOT quit or hide the toolbar.

#### Scenario: Minimize toggles collapse
- **WHEN** the user clicks the minimize (—) control
- **THEN** the toolbar collapses to its title bar, and clicking it again restores the full toolbar
