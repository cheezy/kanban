defmodule KanbanWeb.PrivacyMobileApps do
  @moduledoc """
  The "Mobile apps" section of `/privacy`: what the iPhone, iPad and Android
  apps send, who delivers their notifications, what they keep on the device,
  and how to delete an account.

  Google Play and the App Store both point at this page. The account deletion
  paragraph, `#privacy-account-deletion`, is the address given to Google Play,
  so it reads without signing in and its id must not change.
  """
  use KanbanWeb, :html

  alias KanbanWeb.Sentences

  @doc "Renders the section."
  def privacy_mobile_apps(assigns) do
    ~H"""
    <section id="privacy-mobile-apps" class="mb-10">
      <h2 class="text-2xl font-semibold text-base-content mb-4">
        {gettext("Mobile apps")}
      </h2>
      <p id="privacy-mobile-apps-scope" class="text-base-content leading-relaxed mb-4">
        {Sentences.join([
          gettext(
            "This policy also covers our app for iPhone, iPad and Android, Stride: Kanban for AI Agents."
          ),
          gettext(
            "The app works with the same account and workspace data as the website, and it contains no advertising, analytics or crash reporting."
          )
        ])}
      </p>
      <p id="privacy-mobile-apps-device" class="text-base-content leading-relaxed mb-4">
        {Sentences.join([
          gettext(
            "When you sign in, the app sends us your device's name and model, whether it is a phone or a tablet, the versions of its operating system and of the app, its language and its time zone."
          ),
          gettext(
            "We also record when the device was last used, and our security log records the IP address you signed in from."
          ),
          gettext(
            "We use this to keep you signed in, to show you your devices in your account settings, and to send notifications in your language and at the right time."
          ),
          gettext(
            "If you belong to an Organization, its org-admins can see your signed-in devices and sign them out."
          )
        ])}
      </p>
      <p id="privacy-mobile-apps-approvals" class="text-base-content leading-relaxed mb-4">
        {Sentences.join([
          gettext(
            "The app confirms your approvals with a key it makes on your device: we receive only the public half of that key."
          ),
          gettext(
            "Your device checks your face, fingerprint or screen lock itself, and we never receive them."
          )
        ])}
      </p>
      <p id="privacy-mobile-apps-notifications" class="text-base-content leading-relaxed mb-4">
        {Sentences.join([
          gettext(
            "If you allow notifications, the app also sends us a token that identifies your device to Apple's or Google's notification service, and that service delivers our notifications."
          ),
          gettext(
            "Apple or Google receives the token and the notification: what happened, the identifier and title of the task or goal or the name and date of the target, counts such as how many decisions wait for you, and the internal numbers the app needs to open the right screen."
          ),
          gettext(
            "A notification never contains code, comments, review notes or your email address, and an Organization can have the titles and names left out."
          ),
          gettext(
            "You can turn notifications off in your device's settings at any time, and signing out of the app deletes the token from our servers."
          )
        ])}
      </p>
      <p id="privacy-mobile-apps-storage" class="text-base-content leading-relaxed mb-4">
        {Sentences.join([
          gettext(
            "The app keeps your sign-in and a copy of recent workspace data on your device, so you can read it offline, and removes both when you sign out."
          ),
          gettext(
            "We keep the record of a device you signed out, without its token, until you delete your account."
          )
        ])}
      </p>
      <p id="privacy-account-deletion" class="text-base-content leading-relaxed">
        <strong>{gettext("Deleting your account and its data:")}</strong>
        {Sentences.join([
          gettext(
            "Sign in at stridelikeaboss.com, open Delete account in your account settings and follow the steps there, or email privacy@letstango.ca from the address of your account and we will delete it for you."
          ),
          gettext("Data retention below says what we delete, what we keep and for how long.")
        ])}{Sentences.separator()}<.link
          id="privacy-account-deletion-link"
          href={~p"/users/settings?section=danger_zone"}
          class="text-[var(--ink)] hover:text-[var(--stride-orange)] underline font-medium"
        >{gettext("Open Delete account")}</.link>
      </p>
    </section>
    """
  end
end
