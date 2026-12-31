import { NextResponse } from "next/server";
import pkg from "@/package.json";

export const dynamic = "force-dynamic";

export async function GET() {
  return NextResponse.json(
    {
      version: pkg.version,
      revision: process.env.K_REVISION ?? "local",
    },
    {
      headers: {
        "Cache-Control": "no-store",
      },
    }
  );
}
