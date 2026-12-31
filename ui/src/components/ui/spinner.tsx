import { LoadingIcon } from "@/components/icons";
import type React from "react";
import { cn } from "@/lib/utils";

export function Spinner({
  className,
  ...props
}: React.ComponentProps<typeof LoadingIcon>): React.ReactElement {
  return (
    <LoadingIcon
      aria-hidden={undefined}
      aria-label="Loading"
      className={cn("animate-spin", className)}
      role="status"
      {...props}
    />
  );
}
