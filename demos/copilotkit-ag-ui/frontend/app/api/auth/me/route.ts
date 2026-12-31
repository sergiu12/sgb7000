import { NextRequest, NextResponse } from "next/server";
import { resolveRequestUser } from "@/lib/auth";

export const dynamic = "force-dynamic";

export async function GET(req: NextRequest) {
  const user = await resolveRequestUser(req);
  return NextResponse.json(user, {
    headers: {
      "Cache-Control": "no-store",
    },
  });
}
