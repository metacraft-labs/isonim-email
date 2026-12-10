## The fixture consumer's emails: what a repository that uses
## isonim-email for its own messages would keep beside its code. The
## product (Quillmoor, a note-taking service), its people, addresses and
## codes are fictional.
##
## Written only with the library's public API (`import isonim_email`):
## the layouts, their frame, and an image of the module's own published
## with `asset`. `quillmoor_stories.nim` registers them as stories.
import isonim_email

let
  mark = $asset"assets/quillmoor-mark.png"
  markDark = $asset"assets/quillmoor-mark-dark.png"

proc quillmoorFrame*(title, preheader: string): LayoutFrame =
  ## The product's frame: its mark, header links and footer.
  LayoutFrame(title: title, preheader: preheader,
    brand: "Quillmoor", logo: mark, logoWidth: 120, logoDark: markDark,
    homeUrl: "https://quillmoor.example/",
    links: @[LayoutLink(label: "Notebooks",
        href: "https://quillmoor.example/notebooks"),
      LayoutLink(label: "Help", href: "https://quillmoor.example/help")],
    address: "Quillmoor Ltd., 7 Sample Lane, Exampleton EX1 2AB",
    reason: "You're receiving this because you have a Quillmoor account.",
    legal: "© 2026 Quillmoor Ltd.",
    preferences: "https://quillmoor.example/settings/email")

const welcomeBody = """
# Three things to try first

- **Make a notebook** for each project, and pin the one you use most.
- **Clip a page** from the browser extension: the text, not the clutter.
- **Share a notebook** with a teammate; they edit, you both see it live.

Your workspace is on the *Starter* plan until 31 January 2027.
"""

proc welcome*(): TransactionalLayoutProps =
  ## The welcome email, sent when an account is created.
  TransactionalLayoutProps(
    frame: quillmoorFrame("Welcome to Quillmoor",
      "Your workspace is ready. Three things to try first."),
    heading: "Welcome, Robin",
    intro: "Your workspace, Field Studies, is ready.",
    markdown: welcomeBody,
    actions: @[LayoutLink(label: "Open your workspace",
      href: "https://quillmoor.example/w/field-studies")])

proc invite*(): TransactionalLayoutProps =
  ## An invitation to someone else's notebook.
  TransactionalLayoutProps(
    frame: quillmoorFrame("Sam invited you to a notebook",
      "Join the Coastal Survey notebook in Field Studies."),
    heading: "You're invited to Coastal Survey",
    intro: "Sam Rivera invited you to edit the Coastal Survey notebook " &
      "in the Field Studies workspace.",
    content: proc(r: EmailRenderer; parent: EmailNode) =
      discard r.node(parent, "p", text = "The invitation expires on " &
        "17 December 2026 at 12:00 UTC."),
    actions: @[LayoutLink(label: "Accept the invitation",
      href: "https://quillmoor.example/invites/7c1e")])

proc signInCode*(): SecurityCodeLayoutProps =
  ## A one-time sign-in code.
  SecurityCodeLayoutProps(
    frame: quillmoorFrame("Your Quillmoor sign-in code",
      "Use 482 913 to sign in. It expires in 10 minutes."),
    heading: "Your sign-in code",
    intro: "Enter this code on the sign-in page to finish signing in.",
    code: "482913",
    expires: "10 December 2026, 12:10 UTC",
    magicLink: "https://quillmoor.example/sign-in/magic/9f3b",
    warning: "If you didn't try to sign in, you can ignore this email: " &
      "nobody can sign in without the code.")
