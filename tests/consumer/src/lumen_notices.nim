## tests/consumer/src/lumen_notices.nim — the fixture consumer's emails.
##
## The fixture consumer (`tests/consumer/`) stands for another
## repository that sends email with isonim-email: this module is its
## library code (the templates it sends, built on the library's
## layouts), `../stories/lumen_stories.nim` is its story driver module,
## and `../assets/` holds its own images. "Lumen" is a fictional
## product; every name, address and amount here is made up.
##
## The story driver imports this module as `lumen_notices`, so a build
## of that driver needs `tests/consumer/src` on its search path
## (`ISONIM_EMAIL_STORY_PATHS`, or `--path` of the story-driver tools),
## the way a consumer's own source directory would.
##
## Backend-independent (tree building only): identical on C and JS.
import isonim_email

type
  PlanRenewal* = object
    ## A subscription renewing soon.
    customer*: string
    plan*: string
    renewsOn*: string
    seats*: string
    card*: string
    amount*: string
    manageUrl*: string

  TeamInvite* = object
    ## An invitation to join a team.
    inviter*: string
    team*: string
    role*: string
    expires*: string
    acceptUrl*: string

let
  lumenMark* = $asset"../assets/lumen-mark.png"
  lumenMarkDark* = $asset"../assets/lumen-mark-dark.png"

proc lumenFrame(title, preheader: string): LayoutFrame =
  ## The fictional brand's header and footer.
  LayoutFrame(title: title, preheader: preheader,
    brand: "Lumen", logo: lumenMark, logoWidth: 120,
    logoDark: lumenMarkDark, homeUrl: "https://lumen.example/",
    links: @[LayoutLink(label: "Dashboard",
        href: "https://lumen.example/dashboard"),
      LayoutLink(label: "Help", href: "https://lumen.example/help")],
    address: "Lumen Labs, 7 Sample Lane, Exampleton 00000",
    reason: "You're receiving this because you administer a Lumen " &
      "workspace.",
    legal: "© 2026 Lumen Labs.")

proc renewalReminder*(r: EmailRenderer; d: PlanRenewal): EmailNode =
  ## "Your plan renews soon": the plan, the date, the amount and a link
  ## to manage it.
  receiptLayout(r, ReceiptLayoutProps(
    frame: lumenFrame("Your Lumen plan renews on " & d.renewsOn,
      "The " & d.plan & " plan renews on " & d.renewsOn & " for " &
      d.amount & "."),
    heading: "Your plan renews soon",
    intro: "Hi " & d.customer & ", your " & d.plan & " plan renews " &
      "automatically on " & d.renewsOn & ". Nothing to do if that " &
      "still suits you.",
    summaryCaption: "Renewal",
    summary: @[LayoutRow(label: "Plan", value: d.plan),
      LayoutRow(label: "Seats", value: d.seats),
      LayoutRow(label: "Renews on", value: d.renewsOn),
      LayoutRow(label: "Card", value: d.card)],
    totals: @[LayoutRow(label: "Amount due", value: d.amount)],
    actions: @[LayoutLink(label: "Manage your plan", href: d.manageUrl)],
    note: "Questions about billing? Reply to this email."))

proc teamInvite*(r: EmailRenderer; d: TeamInvite): EmailNode =
  ## "You're invited": who invited the reader, to which team, and the
  ## button that accepts.
  transactionalLayout(r, TransactionalLayoutProps(
    frame: lumenFrame(d.inviter & " invited you to " & d.team,
      "Join " & d.team & " on Lumen as " & d.role & "."),
    heading: "Join " & d.team & " on Lumen",
    intro: d.inviter & " invited you to the " & d.team & " workspace " &
      "as " & d.role & ".",
    markdown: "The invitation expires on **" & d.expires & "**. If " &
      "you weren't expecting it, you can ignore this email.",
    actions: @[LayoutLink(label: "Accept the invitation",
      href: d.acceptUrl)]))

proc sampleRenewal*(): PlanRenewal =
  PlanRenewal(customer: "Robin", plan: "Team", renewsOn: "1 March 2027",
    seats: "8", card: "Card ending 0000", amount: "€96.00",
    manageUrl: "https://lumen.example/billing")

proc sampleRenewalLongNames*(): PlanRenewal =
  PlanRenewal(customer: "Maximiliana Konstantinopoulou-Vanderberghe",
    plan: "Enterprise Unlimited Plus (annual, invoiced)",
    renewsOn: "29 February 2028", seats: "1,250",
    card: "Corporate card ending 0000", amount: "€123,456.78",
    manageUrl: "https://lumen.example/billing/workspaces/" &
      "an-unusually-long-workspace-identifier-0000000000")

proc sampleInvite*(): TeamInvite =
  TeamInvite(inviter: "Sam Example", team: "Northwind Design",
    role: "an editor", expires: "17 January 2027",
    acceptUrl: "https://lumen.example/invites/accept?t=0000")
