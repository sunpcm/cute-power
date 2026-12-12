"use client";

import { State } from "@/components/data";

export default function ErrorPage({ reset }: { reset: () => void }) {
  return <main className="cp-wrap"><State error="页面暂时不可用，请稍后再试。" retry={reset}/></main>;
}
