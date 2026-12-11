import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "PlayLog Online API",
  description: "Accounts, friends, playtime sync, and leaderboards for PlayLog",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en">
      <body style={{ margin: 0, background: "#0b0f14", color: "#e8eef5" }}>
        {children}
      </body>
    </html>
  );
}
