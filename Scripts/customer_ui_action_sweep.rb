#!/usr/bin/env ruby
# frozen_string_literal: true

# Customer-screen sweep for SaneBar 3 (Mac app plus its Safari popup).
#
# What it does, in order:
#   1. Probe: one short driver run that reads the current state of every
#      switch the sweep will touch, the Focus Schedule mode, and whether a
#      Kids Lock PIN is set. The only change it can make is closing a setup
#      guide that is open at launch.
#   2. Main run: ONE driver script that presses every customer control listed
#      in Tests/CustomerUIActions.yml, checks the result after each press, and
#      takes one screenshot per action. It starts in Basic, where Pro controls
#      must open the paywall, buys Pro through the paywall with Apple's local
#      StoreKit test service, runs the other actions in Pro, and refunds the
#      test purchase last. Before the refund it puts every switch,
#      the main switch and the schedule back to the values the probe read,
#      removes the test PIN, closes the guide, and checks that it did.
#   3. Receipt: reads the driver log line by line. An action passes only when
#      every press/set/exists line of its own steps shows the expected result
#      and its screenshot exists with real size. Nothing from the manifest is
#      counted as proof unless a log line backs it.
#
# The driver is a scripted XCUITest (Tests/MacDriverUITests.swift) started by
# Scripts/run_mac_driver.sh under `SaneMaster.rb heavy_run`. It tests the copy
# at SANEBAR_APP_PATH (default: /Applications/SaneBar.app).
#
# Usage:
#   ruby Scripts/customer_ui_action_sweep.rb            # probe, main run, receipt
#   ruby Scripts/customer_ui_action_sweep.rb --plan     # print scripts, run nothing
#   ruby Scripts/customer_ui_action_sweep.rb --from-log outputs/customer-ui/sweep-<id>
#                                                       # rebuild the receipt from a saved run

require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'socket'
require 'time'
require 'yaml'

module SaneBarCustomerUISweep
  REPO_ROOT = File.expand_path('..', __dir__)
  MANIFEST_REL = 'Tests/CustomerUIActions.yml'
  # The About line in Setup shows the app's own version; follow project.yml so a release bump does not break this step.
  SOURCE_VERSION = File.read(File.join(REPO_ROOT, 'project.yml'))[/MARKETING_VERSION:\s*"?(\d+(?:\.\d+)+)/, 1] || abort('project.yml has no MARKETING_VERSION')
  RECEIPT_RELS = ['.sane/customer_ui_action_receipt.json', 'outputs/customer_ui_action_receipt.json'].freeze
  OUTPUT_REL = 'outputs/customer-ui'
  RUNNER_REL = 'Scripts/customer_ui_action_sweep.rb'
  APP_NAME = 'SaneBar'

  APP = 'com.sanebar.app'
  SAFARI = 'com.apple.Safari'
  # Team ID suffix comes from the App Store signing identity (.saneprocess release.team_id).
  TOOLBAR_BUTTON = 'WebExtension-com.sanebar.app.SafariExtension (M78L6FXD48)'
  EXTENSION_CHECKBOX = 'com.sanebar.app.SafariExtension (M78L6FXD48)-checkbox'
  MASTER = 'Master SaneBar Protection'
  YT_SECTION = 'YouTube, Keep search'
  IG_SECTION = 'Instagram, Keep messages'
  YT_ROWS = [
    'Hide Shorts (shelf, tab, search)',
    'Open /shorts links in normal player',
    'Hide Home feed',
    'Hide sidebar recommendations',
    'Hide end screens',
    'Hide comments'
  ].freeze
  IG_ROWS = ['Hide Reels', 'Hide Explore grid', 'Hide suggested posts'].freeze
  OTHER_ROWS = ['Hide Facebook Reels', 'Hide X "For you" timeline', 'Hide Reddit home feed', 'Hide LinkedIn home feed'].freeze
  ALL_ROWS = (YT_ROWS + IG_ROWS + OTHER_ROWS).freeze
  # Labels in the Safari popup on youtube.com (SafariExtension/Resources/rules.json).
  POPUP_YT_ROWS = YT_ROWS
  POPUP_FLIP_ROW = 'Hide comments'
  # The rows ContentView draws with proToggleRow; in Basic their label ends in ", PRO".
  PRO_ROWS = (YT_ROWS.drop(2) + ['Hide suggested posts', 'Hide Reddit home feed', 'Hide LinkedIn home feed']).freeze
  FREE_ROW = 'Hide Shorts (shelf, tab, search)'
  KIDS_UPGRADE = 'Upgrade to Pro to Use Kids Lock'
  PAYWALL = 'Upgrade to SaneBar Pro'
  PRO_ID = 'com.sanebar.app.pro'
  # The test service sells at the price in the StoreKit file, which must match App Store Connect.
  PRO_PRICE = JSON.parse(File.read(File.join(REPO_ROOT, 'SaneBar/SaneBarProducts.storekit')))
                  .fetch('products').find { |p| p['productID'] == PRO_ID }.fetch('displayPrice')
  RELAUNCH_ROW = 'Hide Reddit home feed'
  # Same text as FocusScheduleMode.title and FocusSchedule.humanSummary (Shared/SaneBarSettings.swift).
  SCHEDULES = {
    'always' => { button: 'Always On', summary: 'Barring distractions 24/7' },
    'daily' => { button: 'Daily', summary: 'Every day,' },
    'weekdays' => { button: 'Weekdays', summary: 'Mon-Fri,' },
    'weekends' => { button: 'Weekends', summary: 'Sat-Sun,' }
  }.freeze
  SUBTITLE_FRAGMENT = "barred · Schedule:"
  # Throwaway test PIN, set and removed inside one run. It contains no 4 so a
  # loose text match can never land on the "Set 4-Digit Kids Lock PIN" button.
  TEST_PIN = '2580'
  WRONG_PIN = '1111'
  YOUTUBE_URL = 'https://www.youtube.com/'
  # Source defaults (Shared/SaneBarSettings.swift), used only by --plan.
  DEFAULT_ROWS = {
    'Hide Shorts (shelf, tab, search)' => true, 'Open /shorts links in normal player' => true,
    'Hide Home feed' => false, 'Hide sidebar recommendations' => false, 'Hide end screens' => false,
    'Hide comments' => false, 'Hide Reels' => true, 'Hide Explore grid' => true,
    'Hide suggested posts' => false, 'Hide Facebook Reels' => true, 'Hide X "For you" timeline' => true,
    'Hide Reddit home feed' => false, 'Hide LinkedIn home feed' => false
  }.freeze

  # Every action: its id, proof level, and the exact step and expected-output
  # text the manifest must carry. The sweep refuses to run if they differ.
  ACTIONS = [
    { id: 'main-switch', level: 'runtime_visual',
      steps: ['Open the Sites tab.', 'Click the main switch once.', 'Click the main switch again.'],
      outputs: ['The main switch changes position and the status line reads Status: Paused.',
                'The second click turns protection back on and the status line reads Status: Active.'] },
    { id: 'basic-pro-switches', level: 'full_runtime_completion',
      steps: ['Open the Sites tab in Basic.', 'Click each of the seven Pro switches, closing the paywall each time.',
              'Click a free switch twice.'],
      outputs: ['Each Pro switch carries a PRO badge.', 'Clicking a Pro switch opens the paywall.',
                'The Pro switch stays off.', 'The free switch moves both ways without a paywall.'] },
    { id: 'basic-focus-schedule', level: 'full_runtime_completion',
      steps: ['Click Daily, Weekdays and Weekends in Basic, closing the paywall each time.', 'Click Always On.'],
      outputs: ['Each timed mode opens the paywall and the schedule stays on Always On.',
                'Always On works without a paywall.'] },
    { id: 'basic-safari-popup', level: 'full_runtime_completion',
      steps: ['Open the SaneBar popup on youtube.com in Basic.', 'Click a Pro switch in the popup.',
              'Click a free switch in the popup twice.', 'Close the popup and the tab.'],
      outputs: ['The popup marks the Pro switches PRO and says to open the app to unlock them.',
                'The Pro switch cannot be turned on from the popup.',
                'The free switch moves both ways in the popup.'] },
    { id: 'buy-pro', level: 'full_runtime_completion',
      steps: ['Open the Kids Lock tab in Basic and click Upgrade to Pro to Use Kids Lock.', 'Read the paywall.',
              'Click the Upgrade button.', 'Open the Sites tab.', 'Quit SaneBar and open it again.'],
      outputs: ['Kids Lock offers Pro instead of a PIN.', 'The paywall names the price and offers Restore Purchases.',
                'One Pro purchase is made and the paywall closes.',
                'Kids Lock offers a PIN and the PRO badges are gone.', 'Pro is still on after the relaunch.'] },
    { id: 'focus-schedule-modes', level: 'runtime_visual',
      steps: ['Open the Sites tab.', 'Click Daily in Focus Schedule.', 'Click Weekdays.', 'Click Weekends.',
              'Click Always On.', 'Click the mode that was selected before the test.'],
      outputs: ['The schedule summary under the buttons matches the chosen mode.',
                'Start and End hour rows appear for Daily, Weekdays and Weekends and disappear for Always On.',
                'The original mode is selected again at the end.'] },
    { id: 'sites-youtube-switches', level: 'runtime_visual',
      steps: ['Open the Sites tab.', 'Flip each YouTube switch to the other position.',
              'Flip each YouTube switch back.', 'Turn the YouTube section off, then on again.'],
      outputs: ['Each YouTube switch changes position when clicked.',
                'The barred count in the header follows the switches.',
                'Each YouTube switch returns to its original position.',
                'Turning the YouTube section off hides its switches; turning it on shows them again with their settings kept.'] },
    { id: 'sites-instagram-switches', level: 'runtime_visual',
      steps: ['Open the Sites tab.', 'Flip each Instagram switch to the other position.',
              'Flip each Instagram switch back.', 'Turn the Instagram section off, then on again.'],
      outputs: ['Each Instagram switch changes position when clicked.',
                'The barred count in the header follows the switches.',
                'Each Instagram switch returns to its original position.',
                'Turning the Instagram section off hides its switches; turning it on shows them again with their settings kept.'] },
    { id: 'sites-facebook-x-reddit-linkedin-switches', level: 'runtime_visual',
      steps: ['Open the Sites tab.', 'Flip the Facebook, X, Reddit and LinkedIn switches to the other position.',
              'Flip them back.'],
      outputs: ['Each switch changes position when clicked.',
                'The barred count in the header follows the switches.',
                'Each switch returns to its original position.'] },
    { id: 'relaunch-keeps-switches', level: 'full_runtime_completion',
      steps: ['Flip Hide Reddit home feed in the Sites tab.', 'Quit SaneBar and open it again.',
              'Check the Hide Reddit home feed switch.', 'Put the switch back.'],
      outputs: ['The switch changes position.',
                'After the relaunch the switch keeps the new position.',
                'The switch returns to its original position.'] },
    { id: 'setup-tab', level: 'runtime_visual',
      steps: ['Open the Setup tab.', 'Read the Safari, setup guide, storage and privacy sections.'],
      outputs: ['The Safari section shows an Open Safari Settings button.',
                'The Show setup guide button is present.',
                'The storage and privacy sections show the version, Guides & Help and Email Support.'] },
    { id: 'guide-welcome-skip', level: 'runtime_visual',
      steps: ['Open the Setup tab and click Show setup guide.', 'Read the first screen.', 'Click Skip.'],
      outputs: ['The guide opens on its welcome screen.',
                "The welcome screen has Skip and Let's go, and no Back button.",
                'Skip closes the guide at once.'] },
    { id: 'guide-sites-screen', level: 'runtime_visual',
      steps: ["Click Show setup guide again, then Let's go.", 'Read the second screen.', 'Click Back.',
              "Click Let's go again."],
      outputs: ['The second screen, Six sites. Calmer., appears.', 'Back and Next buttons are shown.',
                'Back returns to the welcome screen.', "Let's go moves forward again."] },
    { id: 'guide-turn-on-screen', level: 'runtime_visual',
      steps: ['Click Next.', 'Click Open Safari Settings.', 'Close Safari Settings and return to SaneBar.'],
      outputs: ['The third screen, Turn it on, offers Open Safari Settings.',
                "Open Safari Settings opens Safari's Extensions settings with SaneBar listed.",
                'SaneBar comes back on the same guide screen.'] },
    { id: 'guide-privacy-screen', level: 'runtime_visual',
      steps: ['Click Next.', 'Read the fourth screen.'],
      outputs: ["The fourth screen explains Safari's permission warning.", 'A link to the privacy promise is shown.'] },
    { id: 'guide-all-set-done', level: 'runtime_visual',
      steps: ['Click Next.', 'Click Done.'],
      outputs: ["The last screen says You're all set when Safari reports the extension on, and Waiting for Safari when it is off.",
                'The last screen has Done and no Skip.',
                'Done closes the guide and shows the Setup tab again.'] },
    { id: 'safari-popup-switches', level: 'runtime_visual',
      steps: ['Open youtube.com in a new Safari tab.', 'Click the SaneBar button in the Safari toolbar.',
              'Flip Hide comments in the popup.', 'Close the popup and open it again.', 'Flip Hide comments back.'],
      outputs: ['The SaneBar popup opens and names the current site.',
                'The popup lists the YouTube switches and no Kids Lock banner.',
                'The switch changes position in the popup.',
                'After closing and reopening the popup the switch keeps the new position.',
                'The switch returns to its original position.'] },
    { id: 'kids-lock-set-pin', level: 'full_runtime_completion',
      steps: ['Open the Kids Lock tab and click Set 4-Digit Kids Lock PIN.', 'Enter a 4-digit PIN on the keypad.',
              'Enter the same PIN again.'],
      outputs: ['The PIN pad asks for the PIN and then for the same PIN again.',
                'Kids Lock turns on: the tab says Kids Lock is Active, the status line says Status: PIN Locked, and Unlock with PIN appears.'] },
    { id: 'kids-lock-switches-locked', level: 'full_runtime_completion',
      steps: ['Open the Sites tab while Kids Lock is on.', 'Click Hide Reddit home feed.', 'Click the main switch.',
              'Click a different Focus Schedule mode.'],
      outputs: ['The Sites tab shows the Kids Lock is ON banner.',
                'Clicking a switch while locked does not change it.',
                'Clicking a switch while locked asks for the PIN.',
                'Focus Schedule buttons are disabled and the schedule does not change.'] },
    { id: 'safari-popup-kids-lock', level: 'full_runtime_completion',
      steps: ['With Kids Lock on, open the SaneBar popup in Safari.', 'Click Hide comments in the popup.',
              'Close the popup.'],
      outputs: ['The popup shows the Kids Lock banner and Status: PIN Locked.',
                'The popup switches cannot be changed while Kids Lock is on.'] },
    { id: 'kids-lock-wrong-pin-pause', level: 'full_runtime_completion',
      steps: ['Open the Kids Lock tab and click Unlock with PIN.', 'Enter a wrong PIN four times.',
              'Enter a wrong PIN a fifth time.'],
      outputs: ['The PIN pad opens for unlocking.',
                'Each wrong PIN shows how many tries are left before a pause.',
                'The fifth wrong PIN pauses PIN entry for 30 seconds with Too many wrong PINs.'] },
    { id: 'kids-lock-unlock', level: 'full_runtime_completion',
      steps: ['Wait for the pause to end.', 'Enter the correct PIN.'],
      outputs: ['The pause ends on its own.',
                'The correct PIN unlocks: the tab says Kids Lock is Off, Remove PIN appears, and the status line no longer says PIN Locked.'] },
    { id: 'kids-lock-remove-pin', level: 'full_runtime_completion',
      steps: ['Click Remove PIN.', 'Enter the PIN.'],
      outputs: ['The PIN pad asks for the current PIN.',
                'The PIN is removed: Set 4-Digit Kids Lock PIN appears again and Remove PIN is gone.'] },
    { id: 'refund-returns-basic', level: 'full_runtime_completion',
      steps: ['Refund the test purchase while SaneBar is open.', 'Open the Kids Lock tab.', 'Open the Sites tab.'],
      outputs: ['Kids Lock asks for Pro again.', 'The PRO badges are back.'] }
  ].freeze

  # ---------------------------------------------------------------------------
  # Driver script builder. Every command carries what the log must show.
  # ---------------------------------------------------------------------------
  class Builder
    attr_reader :cmds

    def initialize
      @cmds = []
      @action = 'setup'
      @step = 0
    end

    def segment(action, step)
      @action = action
      @step = step
      add("mark | #{action} | #{step}", type: :mark)
    end

    def wait(secs)
      add("wait | #{secs}", type: :wait)
    end

    def activate(bundle, optional: false)
      add("activate | #{bundle}", type: :activate, bundle: bundle,
          expect: optional ? { k: :optional } : { k: :logged })
    end

    def launch(bundle)
      add("launch | #{bundle}", type: :launch, bundle: bundle, expect: { k: :logged })
    end

    def terminate(bundle)
      add("terminate | #{bundle}", type: :terminate, bundle: bundle, expect: { k: :logged })
    end

    def key(bundle, key, mods = nil, optional: false)
      line = mods ? "key | #{bundle} | #{key} | #{mods}" : "key | #{bundle} | #{key}"
      add(line, type: :key, bundle: bundle, text: key, expect: optional ? { k: :optional } : { k: :logged })
    end

    def url(address)
      add("url | #{address}", type: :url, text: address, expect: { k: :url })
    end

    def scroll_top(bundle = APP)
      add("scroll | #{bundle} | 3000", type: :scroll, bundle: bundle, expect: { k: :optional })
    end

    def scroll_bottom(bundle = APP)
      add("scroll | #{bundle} | -3000", type: :scroll, bundle: bundle, expect: { k: :optional })
    end

    def windows(bundle)
      add("windows | #{bundle}", type: :windows, bundle: bundle, expect: { k: :observe })
    end

    # what: basic, bought or refund, with Apple's local StoreKit test service.
    def storekit(what, want: nil, proves: nil)
      add("storekit | #{what}", type: :storekit, text: what, expect: { k: :storekit, want: want }, proves: proves)
    end

    # press never aborts the run; enabled: true/false/nil (nil = do not care).
    def press(bundle, kind, text, enabled: true, proves: nil, optional: false, key: nil)
      expect = optional ? { k: :optional } : { k: :press, enabled: enabled }
      add("press | #{bundle} | #{kind} | #{text}", type: :press, bundle: bundle, kind: kind, text: text,
          expect: expect, proves: proves, key: key)
    end

    def pin(digits, optional: false)
      digits.each_char do |d|
        press(APP, 'button', d, optional: optional)
        wait(0.4)
      end
    end

    def set(bundle, label, want, proves: nil, optional: false, key: nil)
      expect = optional ? { k: :optional } : { k: :set, want: want }
      add("set | #{bundle} | #{label} | #{want ? 'on' : 'off'}", type: :set, bundle: bundle, text: label,
          expect: expect, proves: proves, key: key)
    end

    # Click a switch that should refuse to move: expect before == after == current.
    def set_refused(bundle, label, current, proves: nil)
      add("set | #{bundle} | #{label} | #{current ? 'off' : 'on'}", type: :set, bundle: bundle, text: label,
          expect: { k: :set_unchanged, value: current }, proves: proves)
    end

    def exists(bundle, kind, text, present: true, value: nil, value_re: nil, enabled: nil, proves: nil,
               observe: false, key: nil)
      expect = if observe
                 { k: :observe }
               else
                 { k: :exists, present: present, value: value, value_re: value_re, enabled: enabled }
               end
      add("exists | #{bundle} | #{kind} | #{text}", type: :exists, bundle: bundle, kind: kind, text: text,
          expect: expect, proves: proves, key: key)
    end

    def shotwin(bundle, name)
      add("shotwin | #{bundle} | #{name}", type: :shotwin, bundle: bundle, text: name,
          expect: { k: :shot, file: "#{name}.png" })
    end

    def shot(name)
      add("shot | #{name}", type: :shot, text: name, expect: { k: :shot, file: "#{name}.png" })
    end

    # The control just clicked must have opened the paywall; close it again.
    def paywall_opens(proves:, shot: nil)
      exists(APP, 'text', PAYWALL, proves: proves)
      shotwin(APP, shot) if shot
      press(APP, 'button', 'paywall.close')
      wait(1.2)
      exists(APP, 'text', PAYWALL, present: false)
    end

    def tab(name)
      press(APP, 'button', name)
      wait(1)
      scroll_top
      wait(0.5)
    end

    def script_text
      header = [
        '# SaneBar customer UI sweep driver script (generated by Scripts/customer_ui_action_sweep.rb).',
        '# One command per line, fields separated by " | ". "mark" lines are deliberately unknown to the',
        '# driver: it logs them as "UNKNOWN mark | ..." and the sweep uses them to split the log by step.'
      ]
      (header + @cmds.map { |c| c[:line] }).join("\n") + "\n"
    end

    private

    def add(line, type:, bundle: nil, kind: nil, text: nil, expect: nil, proves: nil, key: nil)
      @cmds << { line: line, type: type, bundle: bundle, kind: kind, text: text, expect: expect,
                 action: @action, step: @step, proves: Array(proves), key: key }
      @cmds.last
    end
  end

  # ---------------------------------------------------------------------------
  # Script generation
  # ---------------------------------------------------------------------------
  module Scripts
    module_function

    def probe
      b = Builder.new
      b.segment('probe', 0)
      b.storekit('basic')
      b.activate(APP)
      b.wait(3)
      b.exists(APP, 'button', 'onboarding.skip', observe: true, key: :guide_skip)
      b.exists(APP, 'button', 'onboarding.done', observe: true, key: :guide_done)
      # A guide left open at launch covers the tabs; close it (this marks the guide as seen).
      b.press(APP, 'button', 'onboarding.skip', optional: true)
      b.press(APP, 'button', 'onboarding.done', optional: true)
      b.wait(1)
      b.press(APP, 'button', 'Sites', key: :sites_tab)
      b.wait(1)
      b.scroll_top
      b.wait(0.5)
      b.exists(APP, 'checkbox', MASTER, observe: true, key: :master)
      b.exists(APP, 'text', SUBTITLE_FRAGMENT, observe: true, key: :subtitle)
      b.exists(APP, 'checkbox', YT_SECTION, observe: true, key: [:section, 'youtube'])
      b.exists(APP, 'checkbox', IG_SECTION, observe: true, key: [:section, 'instagram'])
      ALL_ROWS.each { |row| b.exists(APP, 'checkbox', row, observe: true, key: [:row, row]) }
      SCHEDULES.each { |mode, s| b.exists(APP, 'text', s[:summary], observe: true, key: [:schedule, mode]) }
      b.press(APP, 'button', 'Kids Lock', key: :kids_tab)
      b.wait(1)
      b.exists(APP, 'button', KIDS_UPGRADE, observe: true, key: :pin_none)
      b.exists(APP, 'text', 'Kids Lock is Active', observe: true, key: :pin_locked)
      b.exists(APP, 'button', 'Remove PIN', observe: true, key: :pin_set)
      b.press(APP, 'button', 'Sites', optional: true)
      b.wait(1)
      b
    end

    # state: see Probe.state_from_log. Returns [builder, skipped(action id => reason)].
    def main(state)
      b = Builder.new
      skipped = {}
      rows = state[:rows]
      schedule = SCHEDULES.fetch(state[:schedule])
      count_ok = state[:count_checks]
      base_count = state[:count]
      yt_on = state[:sections]['youtube'] == true
      ig_on = state[:sections]['instagram'] == true
      subtitle = ->(n) { "#{n} barred · Schedule: #{SCHEDULES.fetch(state[:schedule])[:button]}" }

      # Setup: app in front, guide closed, Sites tab, protection on for the duration of the run.
      b.segment('setup', 0)
      b.storekit('basic')
      b.activate(APP)
      b.wait(3)
      b.press(APP, 'button', 'onboarding.skip', optional: true)
      b.press(APP, 'button', 'onboarding.done', optional: true)
      b.wait(1)
      b.tab('Sites')
      b.set(APP, MASTER, true) unless state[:master]

      # --- main-switch
      b.segment('main-switch', 0)
      b.tab('Sites')
      b.exists(APP, 'checkbox', MASTER, value: '1')
      b.segment('main-switch', 1)
      b.press(APP, 'checkbox', MASTER, proves: 0)
      b.wait(1.5)
      b.exists(APP, 'checkbox', MASTER, value: '0', proves: 0)
      b.exists(APP, 'text', 'Status: Paused', proves: 0)
      b.exists(APP, 'text', 'All rules paused', proves: 0)
      b.shotwin(APP, 'a01-main-switch-off')
      b.segment('main-switch', 2)
      b.press(APP, 'checkbox', MASTER, proves: 1)
      b.wait(1.5)
      b.exists(APP, 'checkbox', MASTER, value: '1', proves: 1)
      b.exists(APP, 'text', 'Status: Active', proves: 1)

      # --- basic-pro-switches
      if yt_on && ig_on
        b.segment('basic-pro-switches', 0)
        b.tab('Sites')
        PRO_ROWS.each { |r| b.exists(APP, 'checkbox', "#{r}, PRO", proves: 0) }
        b.segment('basic-pro-switches', 1)
        PRO_ROWS.each do |r|
          # A Pro switch saved as on stays on in Basic until someone turns it off.
          b.set(APP, r, false) if rows.fetch(r)
          b.set_refused(APP, r, false, proves: 2)
          b.paywall_opens(proves: 1, shot: r == PRO_ROWS.first ? 'b01-basic-paywall' : nil)
          b.exists(APP, 'checkbox', r, value: '0', proves: 2)
        end
        b.shotwin(APP, 'b02-basic-pro-switches')
        b.segment('basic-pro-switches', 2)
        b.scroll_top
        [!rows.fetch(FREE_ROW), rows.fetch(FREE_ROW)].each { |want| b.set(APP, FREE_ROW, want, proves: 3) }
        b.exists(APP, 'text', PAYWALL, present: false, proves: 3)
      else
        skipped['basic-pro-switches'] = 'The YouTube or Instagram section was off when the sweep started, ' \
                                        'so its Pro switches were hidden.'
      end

      # --- basic-focus-schedule
      b.segment('basic-focus-schedule', 0)
      b.tab('Sites')
      b.press(APP, 'button', SCHEDULES['always'][:button]) unless state[:schedule] == 'always'
      %w[daily weekdays weekends].each do |mode|
        b.press(APP, 'button', SCHEDULES[mode][:button], proves: 0)
        b.wait(1)
        b.paywall_opens(proves: 0)
        b.exists(APP, 'text', SCHEDULES['always'][:summary], proves: 0)
      end
      b.segment('basic-focus-schedule', 1)
      b.press(APP, 'button', SCHEDULES['always'][:button], proves: 1)
      b.wait(1)
      b.exists(APP, 'text', PAYWALL, present: false, proves: 1)
      b.exists(APP, 'text', SCHEDULES['always'][:summary], proves: 1)
      b.shotwin(APP, 'b03-basic-focus-schedule')

      # --- basic-safari-popup
      if yt_on && ig_on
        free = rows.fetch(FREE_ROW)
        b.segment('basic-safari-popup', 0)
        b.activate(SAFARI)
        b.wait(1.5)
        b.key(SAFARI, 't', 'cmd')
        b.wait(1)
        b.url(YOUTUBE_URL)
        b.wait(8)
        b.exists(SAFARI, 'button', TOOLBAR_BUTTON, key: :toolbar_c)
        b.press(SAFARI, 'button', TOOLBAR_BUTTON)
        b.wait(4)
        b.exists(SAFARI, 'text', 'Open the SaneBar app to unlock the PRO switches', proves: 0)
        YT_ROWS.drop(2).each { |r| b.exists(SAFARI, 'checkbox', "#{r} PRO", value: '0', enabled: false, proves: 0) }
        b.shotwin(SAFARI, 'b04-basic-safari-popup')
        b.segment('basic-safari-popup', 1)
        b.press(SAFARI, 'checkbox', POPUP_FLIP_ROW, enabled: false, proves: 1)
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, value: '0', proves: 1)
        b.segment('basic-safari-popup', 2)
        [!free, free].each do |want|
          b.set(SAFARI, FREE_ROW, want, proves: 2)
          b.wait(1)
        end
        b.segment('basic-safari-popup', 3)
        b.key(SAFARI, 'escape')
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, present: false)
        b.key(SAFARI, 'w', 'cmd', optional: true)
        b.wait(1)
        b.activate(APP)
        b.wait(1.5)
      else
        skipped['basic-safari-popup'] = 'The YouTube or Instagram section was off when the sweep started.'
      end

      # --- buy-pro
      b.segment('buy-pro', 0)
      b.tab('Kids Lock')
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN', present: false, proves: 0)
      b.press(APP, 'button', KIDS_UPGRADE, proves: 0)
      b.wait(1.5)
      b.exists(APP, 'text', PAYWALL, proves: 0)
      b.segment('buy-pro', 1)
      # The purchase button starts below the edge of the sheet, where a click would miss it.
      b.scroll_bottom
      b.wait(1)
      b.exists(APP, 'button', "Upgrade for $#{PRO_PRICE}", proves: 1)
      b.exists(APP, 'text', 'One-time purchase. No subscription.', proves: 1)
      b.exists(APP, 'button', 'Restore Purchases', proves: 1)
      b.shotwin(APP, 'b05-paywall')
      b.segment('buy-pro', 2)
      b.press(APP, 'button', "Upgrade for $#{PRO_PRICE}", proves: 2)
      b.wait(6)
      b.exists(APP, 'text', PAYWALL, present: false, proves: 2)
      b.storekit('bought', want: "products=[\"#{PRO_ID}\"]", proves: 2)
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN', proves: 3)
      b.segment('buy-pro', 3)
      b.tab('Sites')
      b.exists(APP, 'checkbox', "#{RELAUNCH_ROW}, PRO", present: false, proves: 3)
      b.shotwin(APP, 'b06-pro-sites')
      b.segment('buy-pro', 4)
      b.terminate(APP)
      b.wait(2)
      b.launch(APP)
      b.wait(5)
      b.tab('Kids Lock')
      b.exists(APP, 'button', KIDS_UPGRADE, present: false, proves: 4)
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN', proves: 4)

      # Pro is on: put back the Pro switches that basic-pro-switches had to turn off.
      b.segment('setup', 1)
      b.tab('Sites')
      PRO_ROWS.each { |r| b.set(APP, r, true) if rows[r] }
      b.scroll_top

      # --- focus-schedule-modes
      b.segment('focus-schedule-modes', 0)
      b.tab('Sites')
      order = %w[daily weekdays weekends always]
      order.each_with_index do |mode, i|
        b.segment('focus-schedule-modes', i + 1)
        b.scroll_top
        b.press(APP, 'button', SCHEDULES[mode][:button], proves: 0)
        b.wait(1)
        b.exists(APP, 'text', SCHEDULES[mode][:summary], proves: 0)
        b.exists(APP, 'text', 'Start', present: mode != 'always', proves: 1)
        b.shotwin(APP, 'a02-focus-schedule-daily') if mode == 'daily'
      end
      b.segment('focus-schedule-modes', 5)
      b.scroll_top
      b.press(APP, 'button', schedule[:button], proves: 2)
      b.wait(1)
      b.exists(APP, 'text', schedule[:summary], proves: 2)

      # --- the three Sites groups
      groups = [
        ['sites-youtube-switches', YT_ROWS, YT_SECTION, 'a03-sites-youtube-flipped', yt_on, 'YouTube'],
        ['sites-instagram-switches', IG_ROWS, IG_SECTION, 'a04-sites-instagram-flipped', ig_on, 'Instagram'],
        ['sites-facebook-x-reddit-linkedin-switches', OTHER_ROWS, nil, 'a05-sites-other-flipped', true, nil]
      ]
      groups.each do |id, group_rows, section, shot_name, section_on, section_name|
        unless section_on
          skipped[id] = "The #{section_name} section was off when the sweep started, so its switches were hidden " \
                        'and their saved values could not be read for a safe restore. Turn the section on and rerun.'
          next
        end
        flipped_count = base_count + group_rows.sum { |r| rows.fetch(r) ? -1 : 1 }
        b.segment(id, 0)
        b.tab('Sites')
        b.segment(id, 1)
        group_rows.each { |r| b.set(APP, r, !rows.fetch(r), proves: 0) }
        b.scroll_top
        b.wait(0.5)
        b.exists(APP, 'text', SUBTITLE_FRAGMENT, value: subtitle.call(flipped_count), proves: 1) if count_ok
        b.shotwin(APP, shot_name)
        b.segment(id, 2)
        group_rows.each { |r| b.set(APP, r, rows.fetch(r), proves: 2) }
        b.scroll_top
        b.wait(0.5)
        b.exists(APP, 'text', SUBTITLE_FRAGMENT, value: subtitle.call(base_count), proves: 1) if count_ok
        next unless section

        probe_row = group_rows.first
        b.segment(id, 3)
        b.set(APP, section, false, proves: 3)
        b.wait(1)
        b.exists(APP, 'checkbox', probe_row, present: false, proves: 3)
        b.set(APP, section, true, proves: 3)
        b.wait(1)
        b.exists(APP, 'checkbox', probe_row, value: rows.fetch(probe_row) ? '1' : '0', proves: 3)
      end
      unless count_ok
        groups.each do |id, *_|
          next if skipped[id]

          skipped[id] = state[:count_note]
        end
      end

      # --- relaunch-keeps-switches
      r0 = rows.fetch(RELAUNCH_ROW)
      b.segment('relaunch-keeps-switches', 0)
      b.tab('Sites')
      b.set(APP, RELAUNCH_ROW, !r0, proves: 0)
      b.segment('relaunch-keeps-switches', 1)
      b.terminate(APP)
      b.wait(2)
      b.launch(APP)
      b.wait(5)
      b.tab('Sites')
      b.segment('relaunch-keeps-switches', 2)
      b.exists(APP, 'checkbox', RELAUNCH_ROW, value: r0 ? '0' : '1', proves: 1)
      b.shotwin(APP, 'a06-relaunch-keeps-switches')
      b.segment('relaunch-keeps-switches', 3)
      b.set(APP, RELAUNCH_ROW, r0, proves: 2)

      # --- setup-tab
      b.segment('setup-tab', 0)
      b.tab('Setup')
      b.segment('setup-tab', 1)
      b.exists(APP, 'text', 'Enable SaneBar in Safari', proves: 0)
      b.exists(APP, 'button', 'Open Safari Settings', proves: 0)
      b.exists(APP, 'text', 'Safari extension is enabled', observe: true, key: :setup_ext_enabled)
      b.exists(APP, 'button', 'setup.showGuide', proves: 1)
      b.exists(APP, 'text', 'Your switches stay on this device', proves: 2)
      b.exists(APP, 'text', "SaneBar #{SOURCE_VERSION}", proves: 2)
      b.exists(APP, 'link', 'Guides & Help', proves: 2)
      b.exists(APP, 'link', 'Email Support', proves: 2)
      b.shotwin(APP, 'a07-setup-tab')

      # --- guide-welcome-skip
      # Guide headings carry a heading trait and are not found as static texts, so they are looked up
      # with the driver's "label" kind (any element by label or value).
      b.segment('guide-welcome-skip', 0)
      b.tab('Setup')
      b.press(APP, 'button', 'setup.showGuide', proves: 0)
      b.wait(1.5)
      b.segment('guide-welcome-skip', 1)
      b.exists(APP, 'label', "Hi, I'm Dave. Let's bring some sanity to Safari.", proves: 0)
      b.exists(APP, 'button', 'onboarding.skip', proves: 1)
      b.exists(APP, 'button', 'onboarding.next', proves: 1)
      b.exists(APP, 'button', 'onboarding.back', present: false, proves: 1)
      b.shotwin(APP, 'a08-guide-welcome')
      b.segment('guide-welcome-skip', 2)
      b.press(APP, 'button', 'onboarding.skip', proves: 2)
      b.wait(1.5)
      b.exists(APP, 'button', 'onboarding.skip', present: false, proves: 2)
      b.exists(APP, 'button', 'setup.showGuide', proves: 2)

      # --- guide-sites-screen (includes Back)
      b.segment('guide-sites-screen', 0)
      b.scroll_top
      b.press(APP, 'button', 'setup.showGuide', proves: 0)
      b.wait(1.5)
      b.exists(APP, 'label', "Hi, I'm Dave. Let's bring some sanity to Safari.", proves: 0)
      b.press(APP, 'button', 'onboarding.next', proves: 0)
      b.wait(1.5)
      b.segment('guide-sites-screen', 1)
      b.exists(APP, 'label', 'Six sites. Calmer.', proves: 0)
      b.exists(APP, 'button', 'onboarding.back', proves: 1)
      b.exists(APP, 'button', 'onboarding.next', proves: 1)
      b.shotwin(APP, 'a09-guide-sites')
      b.segment('guide-sites-screen', 2)
      b.press(APP, 'button', 'onboarding.back', proves: 2)
      b.wait(1.5)
      b.exists(APP, 'label', "Hi, I'm Dave. Let's bring some sanity to Safari.", proves: 2)
      b.exists(APP, 'label', 'Six sites. Calmer.', present: false, proves: 2)
      b.segment('guide-sites-screen', 3)
      b.press(APP, 'button', 'onboarding.next', proves: 3)
      b.wait(1.5)
      b.exists(APP, 'label', 'Six sites. Calmer.', proves: 3)

      # --- guide-turn-on-screen
      b.segment('guide-turn-on-screen', 0)
      b.press(APP, 'button', 'onboarding.next', proves: 0)
      b.wait(1.5)
      b.exists(APP, 'label', 'Turn it on', proves: 0)
      b.exists(APP, 'button', 'onboarding.openSettings', proves: 0)
      b.shotwin(APP, 'a11-guide-turn-on')
      b.segment('guide-turn-on-screen', 1)
      # Safari needs a running process for the extension settings handoff.
      # The app button must still open the pane and expose the checkbox.
      b.activate(SAFARI)
      b.wait(3)
      b.activate(APP)
      b.wait(1)
      b.press(APP, 'button', 'onboarding.openSettings', proves: 1)
      b.wait(5)
      b.exists(SAFARI, 'checkbox', EXTENSION_CHECKBOX, proves: 1, key: :ext_checkbox)
      b.windows(SAFARI)
      b.shot('a11-guide-turn-on-safari-settings')
      b.segment('guide-turn-on-screen', 2)
      # Closes the frontmost Safari window, which is the Settings window the button just opened.
      b.key(SAFARI, 'w', 'cmd')
      b.wait(1)
      b.activate(APP)
      b.wait(1.5)
      b.exists(APP, 'label', 'Turn it on', proves: 2)

      # --- guide-privacy-screen
      b.segment('guide-privacy-screen', 0)
      b.press(APP, 'button', 'onboarding.next', proves: 0)
      b.wait(1.5)
      b.segment('guide-privacy-screen', 1)
      b.exists(APP, 'label', "About that scary warning.", proves: 0)
      b.exists(APP, 'link', 'Read our privacy promise', proves: 1)
      b.shotwin(APP, 'a12-guide-privacy')

      # --- guide-all-set-done (output 0 is judged against the Safari checkbox read above)
      b.segment('guide-all-set-done', 0)
      b.press(APP, 'button', 'onboarding.next')
      b.wait(3)
      b.exists(APP, 'label', "You're all set", observe: true, key: :all_set)
      b.exists(APP, 'label', 'Waiting for Safari', observe: true, key: :waiting)
      b.exists(APP, 'button', 'onboarding.skip', present: false, proves: 1)
      b.exists(APP, 'button', 'onboarding.done', proves: 1)
      b.shotwin(APP, 'a13-guide-all-set')
      b.segment('guide-all-set-done', 1)
      b.press(APP, 'button', 'onboarding.done', proves: 2)
      b.wait(1.5)
      b.exists(APP, 'button', 'onboarding.done', present: false, proves: 2)
      b.exists(APP, 'button', 'setup.showGuide', proves: 2)

      # --- safari-popup-switches
      opened_tab = false
      if yt_on
        c0 = rows.fetch(POPUP_FLIP_ROW)
        opened_tab = true
        b.segment('safari-popup-switches', 0)
        b.activate(SAFARI)
        b.wait(1.5)
        b.key(SAFARI, 't', 'cmd')
        b.wait(1)
        b.url(YOUTUBE_URL)
        b.wait(8)
        b.segment('safari-popup-switches', 1)
        b.exists(SAFARI, 'button', TOOLBAR_BUTTON, proves: 0, key: :toolbar_a)
        b.press(SAFARI, 'button', TOOLBAR_BUTTON, proves: 0)
        b.wait(4)
        b.exists(SAFARI, 'text', 'YouTube (current tab)', proves: 0)
        POPUP_YT_ROWS.each { |r| b.exists(SAFARI, 'checkbox', r, proves: 1) }
        b.exists(SAFARI, 'text', 'Kids Lock is ON. Unlock inside', present: false, proves: 1)
        b.segment('safari-popup-switches', 2)
        b.set(SAFARI, POPUP_FLIP_ROW, !c0, proves: 2)
        b.wait(1)
        b.shotwin(SAFARI, 'a15-safari-popup-flipped')
        b.segment('safari-popup-switches', 3)
        b.activate(APP)
        b.wait(1.5)
        b.activate(SAFARI)
        b.wait(1.5)
        # The popup stays open when Safari loses focus, so close it first; a second press on the
        # toolbar button would only close it.
        b.key(SAFARI, 'escape')
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, present: false, proves: 3)
        b.press(SAFARI, 'button', TOOLBAR_BUTTON, proves: 3)
        b.wait(4)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, value: c0 ? '0' : '1', proves: 3)
        b.segment('safari-popup-switches', 4)
        b.set(SAFARI, POPUP_FLIP_ROW, c0, proves: 4)
        b.wait(1)
        # Close the popup. It stays open when Safari loses focus, and the next press on the toolbar
        # button (in safari-popup-kids-lock) must open it, not close it.
        b.key(SAFARI, 'escape')
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, present: false)
        b.activate(APP)
        b.wait(1.5)
      else
        skipped['safari-popup-switches'] = 'The YouTube section was off when the sweep started, so the value of ' \
                                           'Hide comments could not be read for a safe restore.'
      end

      # --- kids-lock-set-pin
      b.segment('kids-lock-set-pin', 0)
      b.activate(APP)
      b.wait(1)
      b.tab('Kids Lock')
      b.exists(APP, 'text', 'Kids Lock is Off')
      b.press(APP, 'button', 'Set 4-Digit Kids Lock PIN')
      b.wait(1.5)
      b.exists(APP, 'text', 'Create 4-Digit Kids Lock PIN', proves: 0)
      b.segment('kids-lock-set-pin', 1)
      b.pin(TEST_PIN)
      b.wait(1)
      b.exists(APP, 'text', 'Confirm Your 4-Digit PIN', proves: 0)
      b.segment('kids-lock-set-pin', 2)
      b.pin(TEST_PIN)
      b.wait(2)
      b.exists(APP, 'text', 'Kids Lock is Active', proves: 1)
      b.exists(APP, 'button', 'Unlock with PIN', proves: 1)
      b.exists(APP, 'text', 'Status: PIN Locked', proves: 1)
      b.shotwin(APP, 'a16-kids-lock-on')

      # --- kids-lock-switches-locked
      other_mode = state[:schedule] == 'daily' ? 'weekends' : 'daily'
      b.segment('kids-lock-switches-locked', 0)
      b.tab('Sites')
      b.exists(APP, 'text', 'Kids Lock is ON. Unlock with your 4-digit PIN', proves: 0)
      b.segment('kids-lock-switches-locked', 1)
      b.set_refused(APP, RELAUNCH_ROW, r0, proves: 1)
      b.wait(1.5)
      b.exists(APP, 'text', 'Enter PIN to Unlock', proves: 2)
      b.shotwin(APP, 'a17-kids-lock-switch-refused')
      # The PIN sheet covers the window; close it and make sure it is gone before the next click.
      b.press(APP, 'button', 'Cancel')
      b.wait(1.5)
      b.exists(APP, 'text', 'Enter PIN to Unlock', present: false)
      b.segment('kids-lock-switches-locked', 2)
      b.scroll_top
      b.press(APP, 'checkbox', MASTER, enabled: nil)
      b.wait(1.5)
      b.exists(APP, 'checkbox', MASTER, value: '1', proves: 1)
      b.exists(APP, 'text', 'Enter PIN to Unlock', proves: 2)
      b.press(APP, 'button', 'Cancel')
      b.wait(1.5)
      b.exists(APP, 'text', 'Enter PIN to Unlock', present: false)
      b.segment('kids-lock-switches-locked', 3)
      b.scroll_top
      b.exists(APP, 'button', SCHEDULES[other_mode][:button], enabled: false, proves: 3)
      b.press(APP, 'button', SCHEDULES[other_mode][:button], enabled: false, proves: 3)
      b.wait(1)
      b.exists(APP, 'text', schedule[:summary], proves: 3)

      # --- safari-popup-kids-lock
      if yt_on
        c0 = rows.fetch(POPUP_FLIP_ROW)
        b.segment('safari-popup-kids-lock', 0)
        b.activate(SAFARI)
        b.wait(1.5)
        b.exists(SAFARI, 'button', TOOLBAR_BUTTON, proves: 0, key: :toolbar_b)
        b.press(SAFARI, 'button', TOOLBAR_BUTTON, proves: 0)
        b.wait(4)
        b.exists(SAFARI, 'text', 'Kids Lock is ON. Unlock inside the SaneBar app', proves: 0)
        b.exists(SAFARI, 'text', 'Status: PIN Locked', proves: 0)
        b.segment('safari-popup-kids-lock', 1)
        # The popup disables its checkboxes while locked. press clicks anyway (set would scroll
        # the page under the popup looking for a clickable spot); then the value must be unchanged.
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, value: c0 ? '1' : '0', enabled: false, proves: 1)
        b.press(SAFARI, 'checkbox', POPUP_FLIP_ROW, enabled: false, proves: 1)
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, value: c0 ? '1' : '0', proves: 1)
        b.shotwin(SAFARI, 'a18-safari-popup-locked')
        b.segment('safari-popup-kids-lock', 2)
        b.key(SAFARI, 'escape')
        b.wait(1)
        b.exists(SAFARI, 'checkbox', POPUP_FLIP_ROW, present: false)
        b.activate(APP)
        b.wait(1.5)
      else
        skipped['safari-popup-kids-lock'] = skipped['safari-popup-switches']
      end

      # --- kids-lock-wrong-pin-pause
      b.segment('kids-lock-wrong-pin-pause', 0)
      b.activate(APP)
      b.wait(1)
      b.tab('Kids Lock')
      b.press(APP, 'button', 'Unlock with PIN', proves: 0)
      b.wait(1.5)
      b.exists(APP, 'text', 'Enter PIN to Unlock', proves: 0)
      b.segment('kids-lock-wrong-pin-pause', 1)
      4.times do |i|
        b.pin(WRONG_PIN)
        b.wait(1)
        left = 4 - i
        b.exists(APP, 'text', "Incorrect PIN. #{left} #{left == 1 ? 'try' : 'tries'} left before a pause.", proves: 1)
      end
      b.segment('kids-lock-wrong-pin-pause', 2)
      b.pin(WRONG_PIN)
      b.wait(1.5)
      b.exists(APP, 'text', 'Too many wrong PINs. Try again in',
               value_re: 'Too many wrong PINs\. Try again in ([1-2]?\d|30)s\.', proves: 2)
      b.exists(APP, 'button', '1', enabled: false, proves: 2)
      b.shotwin(APP, 'a19-kids-lock-paused')

      # --- kids-lock-unlock
      b.segment('kids-lock-unlock', 0)
      # The first pause is 30 s from the fifth wrong PIN; the checks above already used a few seconds.
      b.wait(31)
      b.exists(APP, 'text', 'Too many wrong PINs', present: false, proves: 0)
      b.segment('kids-lock-unlock', 1)
      b.pin(TEST_PIN)
      b.wait(2)
      b.exists(APP, 'text', 'Kids Lock is Off', proves: 1)
      b.exists(APP, 'button', 'Remove PIN', proves: 1)
      b.exists(APP, 'text', 'Status: PIN Locked', present: false, proves: 1)
      b.shotwin(APP, 'a20-kids-lock-unlocked')

      # --- kids-lock-remove-pin
      b.segment('kids-lock-remove-pin', 0)
      b.press(APP, 'button', 'Remove PIN', proves: 0)
      b.wait(1.5)
      b.exists(APP, 'text', 'Enter Current PIN to Remove', proves: 0)
      b.segment('kids-lock-remove-pin', 1)
      b.pin(TEST_PIN)
      b.wait(2)
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN', proves: 1)
      b.exists(APP, 'button', 'Remove PIN', present: false, proves: 1)
      b.exists(APP, 'text', 'Kids Lock is Off', proves: 1)
      b.shotwin(APP, 'a21-kids-lock-pin-removed')

      # --- cleanup: idempotent, safe to run whatever happened above.
      b.segment('cleanup', 0)
      b.activate(APP, optional: true)
      b.wait(1)
      b.press(APP, 'button', 'Cancel', optional: true)
      b.wait(1.5)
      b.press(APP, 'button', 'onboarding.skip', optional: true)
      b.press(APP, 'button', 'onboarding.done', optional: true)
      b.wait(1)
      b.press(APP, 'button', 'Kids Lock', optional: true)
      b.wait(1)
      b.press(APP, 'button', 'Unlock with PIN', optional: true)
      b.wait(1.5)
      b.pin(TEST_PIN, optional: true)
      b.wait(2)
      b.press(APP, 'button', 'Remove PIN', optional: true)
      b.wait(1.5)
      b.pin(TEST_PIN, optional: true)
      b.wait(2)
      b.press(APP, 'button', 'Cancel', optional: true)
      b.wait(1)
      b.press(APP, 'button', 'Sites', optional: true)
      b.wait(1)
      b.scroll_top
      b.press(APP, 'button', schedule[:button], optional: true)
      b.wait(1)
      b.set(APP, YT_SECTION, true, optional: true) if yt_on
      b.set(APP, IG_SECTION, true, optional: true) if ig_on
      rows.each { |r, v| b.set(APP, r, v, optional: true) }
      b.set(APP, MASTER, state[:master], optional: true)
      if opened_tab
        b.activate(SAFARI, optional: true)
        b.wait(1)
        # Closes the tab the sweep opened for youtube.com.
        b.key(SAFARI, 'w', 'cmd', optional: true)
        b.wait(1)
        b.activate(APP, optional: true)
        b.wait(1.5)
      end

      # Restore check: everything is back to what the probe read.
      b.segment('cleanup', 1)
      b.scroll_top
      b.wait(0.5)
      b.exists(APP, 'checkbox', MASTER, value: state[:master] ? '1' : '0')
      b.exists(APP, 'checkbox', YT_SECTION, value: '1') if yt_on
      b.exists(APP, 'checkbox', IG_SECTION, value: '1') if ig_on
      rows.each { |r, v| b.exists(APP, 'checkbox', r, value: v ? '1' : '0') }
      b.exists(APP, 'text', schedule[:summary])
      b.exists(APP, 'button', 'onboarding.skip', present: false)
      b.press(APP, 'button', 'Kids Lock')
      b.wait(1)
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN')
      b.exists(APP, 'text', 'Status: PIN Locked', present: false)
      b.press(APP, 'button', 'Sites')
      b.wait(1)
      b.scroll_top

      # --- refund-returns-basic: last, because Basic cannot put a Pro switch back on.
      b.segment('refund-returns-basic', 0)
      b.storekit('refund', want: "product=#{PRO_ID}", proves: 0)
      b.wait(5)
      b.segment('refund-returns-basic', 1)
      b.tab('Kids Lock')
      b.exists(APP, 'button', KIDS_UPGRADE, proves: 0)
      b.exists(APP, 'button', 'Set 4-Digit Kids Lock PIN', present: false, proves: 0)
      b.shotwin(APP, 'b07-refund-basic')
      b.segment('refund-returns-basic', 2)
      b.tab('Sites')
      b.exists(APP, 'checkbox', "#{RELAUNCH_ROW}, PRO", proves: 1)

      [b, skipped]
    end
  end

  # ---------------------------------------------------------------------------
  # Driver log parsing and checking
  # ---------------------------------------------------------------------------
  module Log
    module_function

    LINE_RE = /\A\[(?<ts>[^\]]+)\] (?<body>.*)\z/

    def read(path)
      return [] unless File.file?(path)

      File.read(path, encoding: 'UTF-8', invalid: :replace, undef: :replace).split("\n").filter_map do |raw|
        m = LINE_RE.match(raw)
        m ? { ts: m[:ts], body: m[:body] } : nil
      end
    end

    # Groups log lines by the "mark" before them: { [action, step] => [lines] }.
    def segments(lines)
      out = Hash.new { |h, k| h[k] = [] }
      current = %w[preamble 0]
      lines.each do |line|
        if (m = line[:body].match(/\AUNKNOWN mark \| (\S+) \| (\S+)\z/))
          current = [m[1], m[2]]
          next
        end
        out[current] << line
      end
      out
    end

    def prefixes(cmd)
      case cmd[:type]
      when :press then ["press OK #{cmd[:kind]} '#{cmd[:text]}'", "press MISSING #{cmd[:kind]} '#{cmd[:text]}'"]
      when :set then ["set '#{cmd[:text]}' ", "set MISSING '#{cmd[:text]}'"]
      when :exists then ["exists YES #{cmd[:kind]} '#{cmd[:text]}'", "exists NO #{cmd[:kind]} '#{cmd[:text]}'"]
      when :shotwin then ["cropshot #{cmd[:text]}.png ", 'cropshot NOIMAGE', 'cropshot BADRECT']
      when :shot then ["shot #{cmd[:text]}.png "]
      when :activate then ["activate #{cmd[:bundle]}"]
      when :launch then ["launch #{cmd[:bundle]}"]
      when :terminate then ["terminate #{cmd[:bundle]}"]
      when :key then ["key #{cmd[:text]}"]
      when :url then ["url #{cmd[:text]} "]
      when :scroll then ['scroll ']
      when :storekit then ["storekit #{cmd[:text]} "]
      when :windows then ["windows #{cmd[:bundle]}"]
      else []
      end
    end

    def parse(cmd, body)
      data = {}
      case cmd[:type]
      when :press
        data[:found] = body.start_with?('press OK')
        data[:enabled] = body[/ enabled=(true|false)\z/, 1]
      when :set
        if (m = body.match(/ want=(true|false) before=(true|false) after=(true|false)/))
          data[:found] = true
          data[:want] = m[1] == 'true'
          data[:before] = m[2] == 'true'
          data[:after] = m[3] == 'true'
        else
          data[:found] = false
        end
      when :exists
        data[:found] = body.start_with?('exists YES')
        if data[:found]
          raw = body[/ value=(.*) frame=\(/, 1]
          data[:value] = raw && raw.start_with?('Optional(') && raw.end_with?(')') ? raw[9..-2] : raw
          data[:enabled] = body[/ enabled=(true|false)\z/, 1]
        end
      when :url
        data[:field_ok] = body.include?('fieldOK=true')
      end
      data
    end

    # Checks every non-wait command of a plan against the log. Returns one
    # result hash per command (mark/wait commands are left out).
    def check(cmds, lines, shot_dir)
      segs = segments(lines)
      cursors = Hash.new(0)
      cmds.filter_map do |cmd|
        next nil if %i[mark wait].include?(cmd[:type])

        seg_key = [cmd[:action], cmd[:step].to_s]
        seg = segs[seg_key]
        wanted = prefixes(cmd)
        idx = (cursors[seg_key]...seg.length).find { |i| wanted.any? { |p| seg[i][:body].start_with?(p) } }
        result = { line: cmd[:line], action: cmd[:action], step: cmd[:step], proves: cmd[:proves],
                   key: cmd[:key], kind: cmd[:expect] && cmd[:expect][:k] }
        if idx.nil?
          result[:ok] = %i[optional].include?(result[:kind])
          result[:log] = nil
          result[:reason] = 'no driver log line for this command (the run stopped or the command was skipped)'
          next result
        end
        cursors[seg_key] = idx + 1
        body = seg[idx][:body]
        result[:log] = "[#{seg[idx][:ts]}] #{body}"
        result[:data] = parse(cmd, body)
        ok, reason = judge(cmd, body, result[:data], shot_dir)
        result[:ok] = ok
        result[:reason] = reason unless ok
        result
      end
    end

    def judge(cmd, body, data, shot_dir)
      e = cmd[:expect] || { k: :observe }
      case e[:k]
      when :optional, :observe, :logged
        [true, nil]
      when :storekit
        ok = body.start_with?("storekit #{cmd[:text]} OK") && (e[:want].nil? || body.include?(e[:want]))
        ok ? [true, nil] : [false, "StoreKit test service: #{body}"]
      when :url
        data[:field_ok] ? [true, nil] : [false, 'Safari address field did not hold the URL']
      when :press
        return [false, "control not found: #{cmd[:text]}"] unless data[:found]
        return [true, nil] if e[:enabled].nil? || data[:enabled] == e[:enabled].to_s

        [false, "control enabled=#{data[:enabled]}, expected enabled=#{e[:enabled]}"]
      when :set
        return [false, "switch not found: #{cmd[:text]}"] unless data[:found]
        return [true, nil] if data[:after] == e[:want]

        [false, "switch is #{data[:after] ? 'on' : 'off'} after the click, expected #{e[:want] ? 'on' : 'off'}"]
      when :set_unchanged
        return [false, "switch not found: #{cmd[:text]}"] unless data[:found]
        return [true, nil] if data[:before] == e[:value] && data[:after] == e[:value]

        [false, "locked switch moved: before=#{data[:before]} after=#{data[:after]}"]
      when :exists
        if e[:present] == false
          return data[:found] ? [false, "#{cmd[:text]} is present but should be gone"] : [true, nil]
        end
        return [false, "#{cmd[:text]} not found"] unless data[:found]
        if e[:value] && data[:value] != e[:value]
          return [false, "#{cmd[:text]} value=#{data[:value].inspect}, expected #{e[:value].inspect}"]
        end
        if e[:value_re] && !Regexp.new("\\A#{e[:value_re]}\\z").match?(data[:value].to_s)
          return [false, "#{cmd[:text]} value=#{data[:value].inspect} does not match #{e[:value_re]}"]
        end
        if !e[:enabled].nil? && data[:enabled] != e[:enabled].to_s
          return [false, "#{cmd[:text]} enabled=#{data[:enabled]}, expected #{e[:enabled]}"]
        end

        [true, nil]
      when :shot
        return [false, 'screenshot command failed in the driver'] if body.include?('NOIMAGE') || body.include?('BADRECT')

        Shots.issue(File.join(shot_dir, e[:file])).then { |issue| issue ? [false, issue] : [true, nil] }
      else
        [false, "unknown expectation #{e[:k]}"]
      end
    end
  end

  module Shots
    module_function

    # Mirrors the contract's minimum: PNG, at least 80x80 pixels.
    def issue(path)
      return "screenshot file missing: #{File.basename(path)}" unless File.file?(path)
      return "screenshot file is too small to be real (#{File.size(path)} bytes)" if File.size(path) < 2048

      head = File.binread(path, 24)
      return 'screenshot is not a PNG' unless head&.start_with?("\x89PNG\r\n\x1A\n".b) && head.bytesize >= 24

      w, h = head.byteslice(16, 8).unpack('NN')
      return "screenshot is #{w}x#{h}, below 80x80" if w < 80 || h < 80

      nil
    end
  end

  # ---------------------------------------------------------------------------
  # Probe: turn the probe log into the starting state
  # ---------------------------------------------------------------------------
  module Probe
    module_function

    def default_state
      rows = DEFAULT_ROWS.dup
      {
        assumed: true, guide_open: false, master: true, sections: { 'youtube' => true, 'instagram' => true },
        rows: rows, schedule: 'always', pin: :none, count: count_for(rows, true, true), count_checks: true,
        subtitle: nil, problems: [], notes: ['--plan uses the source defaults; a real run reads the state first.']
      }
    end

    def count_for(rows, yt_on, ig_on)
      n = 0
      n += YT_ROWS.count { |r| rows[r] } if yt_on
      n += IG_ROWS.count { |r| rows[r] } if ig_on
      n + OTHER_ROWS.count { |r| rows[r] }
    end

    def state_from_results(results)
      by_key = {}
      results.each { |r| by_key[r[:key]] = r if r[:key] }
      found = ->(k) { by_key[k] && by_key[k][:data] && by_key[k][:data][:found] }
      value = ->(k) { by_key[k] && by_key[k][:data] && by_key[k][:data][:value] }
      problems = []
      notes = []

      master_val = value.call(:master)
      problems << 'could not read the main switch' unless found.call(:master) && %w[0 1].include?(master_val)
      sections = {}
      { 'youtube' => YT_SECTION, 'instagram' => IG_SECTION }.each do |name, _label|
        v = value.call([:section, name])
        sections[name] = found.call([:section, name]) && %w[0 1].include?(v) ? v == '1' : nil
        problems << "could not read the #{name} section switch" if sections[name].nil?
      end
      rows = {}
      ALL_ROWS.each do |r|
        v = value.call([:row, r])
        rows[r] = v == '1' if found.call([:row, r]) && %w[0 1].include?(v)
      end
      (OTHER_ROWS - rows.keys).each { |r| problems << "could not read switch #{r}" }
      YT_ROWS.each { |r| problems << "could not read switch #{r}" if sections['youtube'] && !rows.key?(r) }
      IG_ROWS.each { |r| problems << "could not read switch #{r}" if sections['instagram'] && !rows.key?(r) }

      modes = SCHEDULES.keys.select { |m| found.call([:schedule, m]) }
      problems << "could not tell the Focus Schedule mode (matches: #{modes.inspect})" unless modes.length == 1

      pin = if found.call(:pin_locked) then :locked
            elsif found.call(:pin_none) then :none
            elsif found.call(:pin_set) then :set
            else :unknown
            end
      problems << 'a Kids Lock PIN is already set; remove it in the app before the sweep' if %i[locked set].include?(pin)
      problems << 'could not read the Kids Lock state' if pin == :unknown

      count = count_for(rows, sections['youtube'], sections['instagram'])
      subtitle = value.call(:subtitle)
      count_checks = true
      if master_val == '1' && modes.length == 1
        expected = "#{count} barred · Schedule: #{SCHEDULES[modes.first][:button]}"
        unless subtitle == expected
          count_checks = false
          notes << "header read #{subtitle.inspect} but the switches add up to #{expected.inspect}; " \
                   'barred-count checks are left out and the three Sites actions fail on that output'
        end
      end

      {
        assumed: false,
        guide_open: found.call(:guide_skip) || found.call(:guide_done) ? true : false,
        master: master_val == '1', sections: sections, rows: rows, schedule: modes.first || 'always',
        pin: pin, count: count, count_checks: count_checks,
        count_note: count_checks ? nil : 'The barred count in the header did not match the switches read by the probe.',
        subtitle: subtitle, problems: problems, notes: notes
      }
    end

    def describe(state)
      on = ->(v) { v ? 'on' : 'off' }
      parts = []
      parts << (state[:assumed] ? 'Assumed source defaults (no probe)' : 'Probe run before the sweep read')
      parts << "main switch #{on.call(state[:master])}"
      parts << "YouTube section #{on.call(state[:sections]['youtube'])}"
      parts << "Instagram section #{on.call(state[:sections]['instagram'])}"
      parts << "#{state[:rows].count { |_k, v| v }} of #{state[:rows].length} readable site switches on"
      parts << "Focus Schedule #{SCHEDULES[state[:schedule]][:button]}"
      parts << "Kids Lock PIN #{state[:pin] == :none ? 'not set' : state[:pin]}"
      parts << 'setup guide was open at launch and was closed' if state[:guide_open]
      "#{parts.join('; ')}."
    end
  end

  # ---------------------------------------------------------------------------
  # Main program
  # ---------------------------------------------------------------------------
  class Sweep
    def initialize(argv)
      @mode = :run
      @from_dir = nil
      @execution_evidence = nil
      i = 0
      while i < argv.length
        case argv[i]
        when '--plan' then @mode = :plan
        when '--from-log'
          @mode = :from_log
          @from_dir = argv[i + 1] or abort('--from-log needs a folder')
          i += 1
        when '--execution-evidence'
          @execution_evidence = argv[i + 1] or abort('--execution-evidence needs a path')
          i += 1
        when '-h', '--help'
          puts File.read(__FILE__).lines[2..26].map { |l| l.sub(/\A# ?/, '') }.join
          exit 0
        else
          abort("unknown option: #{argv[i]} (use --plan, --from-log DIR, --execution-evidence PATH)")
        end
        i += 1
      end
    end

    def run
      Dir.chdir(REPO_ROOT) do
        case @mode
        when :plan then plan
        when :from_log then from_log
        else live
        end
      end
    end

    private

    # ---- --plan
    def plan
      issues = manifest_issues
      probe = Scripts.probe
      state = Probe.default_state
      main, skipped = Scripts.main(state)
      puts '=== Actions (in run order) ==='
      ACTIONS.each_with_index do |a, i|
        puts format('%2d. %-42s %s', i + 1, a[:id], a[:level])
        a[:steps].each_with_index { |s, j| puts "      step #{j}: #{s}" }
      end
      puts
      puts "Manifest check: #{issues.empty? ? 'steps, outputs and proof levels match the sweep' : 'MISMATCH'}"
      issues.each { |m| puts "  - #{m}" }
      skipped.each { |id, why| puts "Skipped in this plan: #{id}: #{why}" }
      puts
      puts "SaneMaster: #{sanemaster_path || 'NOT FOUND (set SANEMASTER_PATH)'}"
      puts
      puts '=== Probe driver script ==='
      puts probe.script_text
      puts "=== Main driver script (#{Probe.describe(state)}) ==="
      puts main.script_text
      counts = main.cmds.group_by { |c| c[:type] }.transform_values(&:length)
      puts "=== #{main.cmds.length} main lines: #{counts.map { |k, v| "#{k}=#{v}" }.join(', ')}"
      waits = main.cmds.select { |c| c[:type] == :wait }.sum { |c| c[:line].split(' | ').last.to_f }
      puts "=== fixed waits in the main script: #{waits.round} s"
    end

    # ---- live run
    def live
      require_mini!
      issues = manifest_issues
      abort("Manifest and sweep disagree:\n  #{issues.join("\n  ")}") unless issues.empty?
      sanemaster!
      run_driver = driver_script!

      run_id = Time.now.utc.strftime('%Y%m%dT%H%M%SZ')
      dir = File.join(REPO_ROOT, OUTPUT_REL, "sweep-#{run_id}")
      FileUtils.mkdir_p(dir)
      started_at = Time.now.utc
      contract = contract_report
      meta = {
        'started_at' => started_at.iso8601,
        'host' => Socket.gethostname,
        'manifest_sha256_at_capture' => contract['manifest_sha256'],
        'source_fingerprint_at_capture' => contract['source_fingerprint'],
        'runtime_candidate' => app_candidate,
        'execution_evidence_path' => @execution_evidence
      }
      write_json(File.join(dir, 'run-meta.json'), meta)

      probe = Scripts.probe
      File.write(File.join(dir, 'probe-script.txt'), probe.script_text)
      puts "Probe run (reads current state) -> #{rel(dir)}/probe"
      drive('sanebar-customer-ui-probe', run_driver, File.join(dir, 'probe-script.txt'), File.join(dir, 'probe'))
      probe_results = Log.check(probe.cmds, Log.read(File.join(dir, 'probe', 'driver.log')), File.join(dir, 'probe'))
      state = Probe.state_from_results(probe_results)
      write_json(File.join(dir, 'probe-state.json'), state)
      unless state[:problems].empty?
        warn "Probe stopped the sweep before any change:\n  #{state[:problems].join("\n  ")}"
        warn "Probe log: #{rel(dir)}/probe/driver.log"
        exit 1
      end
      puts Probe.describe(state)

      main, = Scripts.main(state)
      File.write(File.join(dir, 'main-script.txt'), main.script_text)
      puts "Main run -> #{rel(dir)}/main"
      drive('sanebar-customer-ui-main', run_driver, File.join(dir, 'main-script.txt'), File.join(dir, 'main'))
      finish(dir)
    end

    # ---- --from-log
    def from_log
      dir = File.expand_path(@from_dir, REPO_ROOT)
      abort("not a folder: #{dir}") unless File.directory?(dir)
      issues = manifest_issues
      abort("Manifest and sweep disagree:\n  #{issues.join("\n  ")}") unless issues.empty?
      finish(dir)
    end

    def finish(dir)
      meta_path = File.join(dir, 'run-meta.json')
      abort("missing #{rel(meta_path)}") unless File.file?(meta_path)
      meta = JSON.parse(File.read(meta_path))
      probe = Scripts.probe
      probe_results = Log.check(probe.cmds, Log.read(File.join(dir, 'probe', 'driver.log')), File.join(dir, 'probe'))
      state = Probe.state_from_results(probe_results)
      abort("probe found problems, no main run to judge: #{state[:problems].join('; ')}") unless state[:problems].empty?

      main, skipped = Scripts.main(state)
      saved = File.file?(File.join(dir, 'main-script.txt')) ? File.read(File.join(dir, 'main-script.txt')) : nil
      if saved && saved != main.script_text
        abort('The saved main-script.txt differs from what this sweep generates from the same probe. ' \
              'The sweep changed since the capture; run it again instead of rebuilding.')
      end
      main_dir = File.join(dir, 'main')
      log_path = File.join(main_dir, 'driver.log')
      lines = Log.read(log_path)
      results = Log.check(main.cmds, lines, main_dir)
      write_json(File.join(dir, 'evaluation.json'), results)

      receipt = build_receipt(meta, state, results, skipped, dir, lines)
      payload = "#{JSON.pretty_generate(receipt)}\n"
      RECEIPT_RELS.each do |r|
        path = File.join(REPO_ROOT, r)
        # The contract reads the newest receipt of the two paths; write .sane always and
        # overwrite outputs/ only if one is already there, so a stale copy never wins.
        next unless r.start_with?('.sane/') || File.exist?(path)

        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, payload)
      end
      summarize(receipt)
      verify_with_contract(receipt)
    end

    def build_receipt(meta, state, results, skipped, dir, lines)
      log_rel = rel(File.join(dir, 'main', 'driver.log'))
      action_results = {}
      screenshots = []
      ACTIONS.each do |spec|
        id = spec[:id]
        mine = results.select { |r| r[:action] == id }
        reasons = []
        reasons << skipped[id] if skipped[id]
        if %w[basic-safari-popup safari-popup-switches safari-popup-kids-lock].include?(id)
          gate = mine.find { |r| %i[toolbar_a toolbar_b toolbar_c].include?(r[:key]) }
          if gate && !gate[:ok]
            reasons.unshift('SaneBar is not enabled in Safari (no SaneBar button in the Safari toolbar)')
          end
        end

        steps_evidence = {}
        covered = []
        spec[:steps].each_with_index do |text, i|
          checked = mine.select { |r| r[:step] == i && !%i[optional observe].include?(r[:kind]) }
          bad = checked.reject { |r| r[:ok] }
          steps_evidence[text] = checked.map { |r| r[:log] || "(no log line) #{r[:line]}" }
          if checked.empty?
            reasons << "step #{i} (#{text}) has no checked driver lines" unless skipped[id]
          elsif bad.empty?
            covered << text
          else
            bad.each { |r| reasons << "step #{i}: #{r[:line]} -> #{r[:reason]}" }
          end
        end

        assertions = []
        spec[:outputs].each_with_index do |text, k|
          ok, lines_for = output_observed(id, k, mine, results)
          if ok
            assertions << "#{text} Observed: #{lines_for.join(' / ')}"
          elsif !skipped[id]
            reasons << "expected output not observed: #{text}"
          end
        end

        shots = mine.select { |r| r[:kind] == :shot }
        good_shots = shots.select { |r| r[:ok] }.map { |r| rel(File.join(dir, 'main', r[:line].split(' | ').last + '.png')) }
        reasons << 'no valid screenshot for this action' if good_shots.empty? && !skipped[id]
        screenshots.concat(good_shots)

        passed = reasons.empty? && covered.length == spec[:steps].length
        evidence = good_shots.map do |path|
          { type: 'screenshot', detail: "Driver capture taken during #{id} (after the change it checks)", path: path }
        end
        if mine.any? { |r| r[:log] }
          evidence << { type: 'log', detail: "Driver log for #{id}: #{mine.count { |r| r[:log] }} command lines checked", path: log_rel }
        end
        inputs = mine.select { |r| r[:log] && r[:log] =~ /\] (press OK|set '|url |key |terminate |launch |storekit )/ }.map { |r| r[:log] }

        action_results[id] = {
          status: passed ? 'passed' : 'failed',
          proof_level: spec[:level],
          failure_reasons: reasons.uniq,
          functional_state: {
            status: passed ? 'established' : 'not_established',
            detail: Probe.describe(state)
          },
          inputs: inputs,
          output_assertions: assertions,
          workflow: {
            runner: RUNNER_REL,
            driver: 'Tests/MacDriverUITests.swift via Scripts/run_mac_driver.sh under SaneMaster heavy_run',
            outcome: passed ? "passed: #{mine.count { |r| r[:ok] && r[:log] }} driver lines matched the expected state" : "failed: #{reasons.first}",
            steps_covered: covered,
            steps_evidence: steps_evidence,
            artifacts: (good_shots + (mine.any? { |r| r[:log] } ? [log_rel] : [])).uniq
          },
          evidence: evidence
        }
      end

      cleanup = results.select { |r| r[:action] == 'cleanup' && r[:step].to_s == '1' }
      restore_ok = cleanup.any? && cleanup.all? { |r| r[:ok] }
      all_passed = action_results.values.all? { |r| r[:status] == 'passed' }
      {
        app: APP_NAME,
        status: all_passed && restore_ok ? 'passed' : 'failed',
        host: meta['host'],
        generated_at: (lines.first ? Time.parse(lines.first[:ts]).utc.iso8601 : meta['started_at']),
        receipt_written_at: Time.now.utc.iso8601,
        manifest_sha256: Digest::SHA256.file(File.join(REPO_ROOT, MANIFEST_REL)).hexdigest,
        manifest_sha256_at_capture: meta['manifest_sha256_at_capture'],
        source_fingerprint: meta['source_fingerprint_at_capture'],
        tested_action_ids: ACTIONS.map { |a| a[:id] },
        action_results: action_results,
        screenshots: screenshots.uniq,
        state_restore: {
          status: restore_ok ? 'passed' : 'failed',
          checks: cleanup.map { |r| { line: r[:line], ok: r[:ok], log: r[:log], reason: r[:reason] }.compact }
        },
        starting_state: state.reject { |k, _| %i[problems].include?(k) },
        runtime_candidate: meta['runtime_candidate'],
        evidence: {
          run_folder: rel(dir),
          driver_log: log_rel,
          probe_log: rel(File.join(dir, 'probe', 'driver.log')),
          main_script: rel(File.join(dir, 'main-script.txt')),
          evaluation: rel(File.join(dir, 'evaluation.json')),
          execution_evidence_path: meta['execution_evidence_path']
        }.compact
      }
    end

    # Output k of an action is observed when every command that proves it passed.
    # One output is judged across actions: the guide's last screen must match the
    # Safari extension checkbox that guide-turn-on-screen read.
    def output_observed(id, k, mine, results)
      if id == 'guide-all-set-done' && k.zero?
        ext = results.find { |r| r[:key] == :ext_checkbox }
        all_set = mine.find { |r| r[:key] == :all_set }
        waiting = mine.find { |r| r[:key] == :waiting }
        return [false, []] unless ext && ext[:ok] && all_set && waiting && all_set[:log] && waiting[:log]

        on = ext[:data][:value] == '1'
        shown = on ? all_set : waiting
        return [shown[:data][:found] == true, [ext[:log], shown[:log]]]
      end
      provers = mine.select { |r| r[:proves].include?(k) }
      return [false, []] if provers.empty?

      [provers.all? { |r| r[:ok] }, provers.map { |r| r[:log] }.compact]
    end

    def summarize(receipt)
      puts
      puts "Receipt: #{RECEIPT_RELS.first} status=#{receipt[:status]}"
      receipt[:action_results].each do |id, r|
        puts format('  %-6s %s', r[:status], id)
        r[:failure_reasons].first(3).each { |m| puts "           - #{m}" }
      end
      puts "  state restore: #{receipt[:state_restore][:status]}"
      receipt[:state_restore][:checks].reject { |c| c[:ok] }.each { |c| puts "           - #{c[:line]} -> #{c[:reason]}" }
    end

    def verify_with_contract(receipt)
      report = contract_report(strict: true)
      issues = Array(report['issues'])
      puts
      puts "SaneProcess contract (--strict-visual): #{report['ok'] ? 'ok' : "#{issues.length} issue(s)"}"
      issues.first(40).each { |m| puts "  - #{m}" }
      exit(receipt[:status] == 'passed' && report['ok'] ? 0 : 1)
    end

    # ---- manifest vs sweep
    def manifest_issues
      path = File.join(REPO_ROOT, MANIFEST_REL)
      return ["missing #{MANIFEST_REL}"] unless File.file?(path)

      manifest = YAML.safe_load(File.read(path), aliases: false) || {}
      issues = []
      issues << "manifest app must be #{APP_NAME}" unless manifest['app'].to_s == APP_NAME
      actions = Array(manifest['actions']).reject { |a| a['release_required'] == false }
      by_id = actions.to_h { |a| [a['id'].to_s, a] }
      ACTIONS.each do |spec|
        m = by_id[spec[:id]]
        next issues << "#{spec[:id]}: not in the manifest" unless m

        issues << "#{spec[:id]}: steps differ" unless Array(m['steps']) == spec[:steps]
        issues << "#{spec[:id]}: expected_outputs differ" unless Array(m['expected_outputs']) == spec[:outputs]
        issues << "#{spec[:id]}: required_proof_level differs" unless m['required_proof_level'].to_s == spec[:level]
      end
      (by_id.keys - ACTIONS.map { |a| a[:id] }).each { |id| issues << "#{id}: in the manifest but the sweep has no driver steps for it" }
      issues
    end

    # ---- environment
    def require_mini!
      host = Socket.gethostname.to_s.downcase
      return if host.include?('mini')

      name, status = Open3.capture2('/usr/sbin/scutil', '--get', 'ComputerName')
      return if status.success? && name.downcase.include?('mac mini')

      abort("Run the sweep on the Mac mini (this host is #{host}). --plan and --from-log work anywhere.")
    end

    def driver_script!
      File.join(REPO_ROOT, 'Scripts', 'run_mac_driver.sh')
    end

    def sanemaster_path
      env = ENV['SANEMASTER_PATH']
      return File.expand_path(env) if env && File.file?(File.expand_path(env))

      dir = REPO_ROOT
      until dir == File.dirname(dir)
        candidate = File.join(dir, 'infra', 'SaneProcess', 'scripts', 'SaneMaster.rb')
        return candidate if File.file?(candidate)

        dir = File.dirname(dir)
      end
      candidate = File.join(Dir.home, 'SaneApps', 'infra', 'SaneProcess', 'scripts', 'SaneMaster.rb')
      File.file?(candidate) ? candidate : nil
    end

    def sanemaster!
      sanemaster_path || abort('SaneMaster.rb not found. Set SANEMASTER_PATH to infra/SaneProcess/scripts/SaneMaster.rb.')
    end

    def drive(label, run_driver, script, dest)
      FileUtils.mkdir_p(dest)
      cmd = [RbConfig.ruby, sanemaster!, 'heavy_run', '--name', label, '--', run_driver, script, dest]
      File.open("#{dest}.out", 'w') do |out|
        Open3.popen2e(*cmd, chdir: REPO_ROOT) do |_in, oe, thr|
          oe.each_line do |line|
            print line
            out.write(line)
          end
          status = thr.value
          warn "#{label}: driver exited with #{status.exitstatus}; judging whatever the log holds" unless status.success?
        end
      end
    end

    # Manifest hash and source fingerprint come from the contract itself
    # (SaneMaster customer_ui_contract --json), the same way the SaneClick sweep gets them.
    def contract_report(strict: false)
      args = [RbConfig.ruby, sanemaster!, 'customer_ui_contract', '--json', '--no-exit']
      args << '--strict-visual' if strict
      out, err, status = Open3.capture3({ 'SANEMASTER_SUPPRESS_WORKFLOW_RECEIPT' => '1' }, *args, chdir: REPO_ROOT)
      abort("customer_ui_contract failed: #{out}#{err}") unless status.success?
      json = out.lines.drop_while { |l| !l.lstrip.start_with?('{') }.join
      abort("customer_ui_contract printed no JSON: #{out}#{err}") if json.strip.empty?
      JSON.parse(json)
    end

    def app_candidate
      path = ENV['SANEBAR_APP_PATH'] || File.join('/Applications', "#{APP_NAME}.app")
      plist = File.join(path, 'Contents', 'Info.plist')
      return { 'app_path' => path, 'note' => 'Info.plist not found' } unless File.file?(plist)

      read = lambda do |k|
        out, st = Open3.capture2e('/usr/bin/plutil', '-extract', k, 'raw', '-o', '-', plist)
        st.success? ? out.strip : nil
      end
      { 'app_path' => path, 'app_version' => read.call('CFBundleShortVersionString'),
        'app_build' => read.call('CFBundleVersion'), 'bundle_id' => read.call('CFBundleIdentifier') }
    end

    def write_json(path, obj)
      File.write(path, "#{JSON.pretty_generate(obj)}\n")
    end

    def rel(path)
      abs = File.expand_path(path, REPO_ROOT)
      abs.start_with?("#{REPO_ROOT}/") ? abs.delete_prefix("#{REPO_ROOT}/") : abs
    end
  end
end

SaneBarCustomerUISweep::Sweep.new(ARGV).run if File.expand_path($PROGRAM_NAME) == File.expand_path(__FILE__)
