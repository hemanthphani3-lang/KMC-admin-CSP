import React, { useEffect, useRef, useState } from "react";
import { getSupabaseClient, invokeEdgeFunction } from "@/lib/supabase";
import { Alert, Button } from "@/components/ui/primitives";

export function PrivateMediaImage({
  bucket,
  storagePath,
  alt,
  buttonLabel = "Load Signed Image (Audited)",
  className = "mt-2 max-h-64 w-full rounded border border-slate-200 bg-slate-50 object-contain",
}: {
  bucket: string;
  storagePath: string;
  alt: string;
  buttonLabel?: string;
  className?: string;
}) {
  const [imageSrc, setImageSrc] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const blobUrlRef = useRef<string | null>(null);

  useEffect(() => {
    return () => {
      if (blobUrlRef.current) {
        URL.revokeObjectURL(blobUrlRef.current);
        blobUrlRef.current = null;
      }
    };
  }, []);

  const setBlobSource = (blob: Blob) => {
    if (blobUrlRef.current) {
      URL.revokeObjectURL(blobUrlRef.current);
    }
    const objUrl = URL.createObjectURL(blob);
    blobUrlRef.current = objUrl;
    setImageSrc(objUrl);
  };

  const loadImage = async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const res = await invokeEdgeFunction<{ signed_url: string }>("get-signed-media-url", {
        bucket,
        storagePath,
      });
      if (!res?.signed_url) {
        throw new Error("No signed URL returned for private media object.");
      }
      if (res.signed_url.startsWith("blob:")) {
        blobUrlRef.current = res.signed_url;
      }
      setImageSrc(res.signed_url);
    } catch (err) {
      try {
        const { data: blobData, error: dlErr } = await getSupabaseClient()
          .storage.from(bucket)
          .download(storagePath);
        if (dlErr || !blobData) {
          throw new Error(
            dlErr?.message ?? (err instanceof Error ? err.message : "Unable to load private image.")
          );
        }
        setBlobSource(blobData);
      } catch (fallbackErr) {
        setErrorMsg(
          fallbackErr instanceof Error
            ? fallbackErr.message
            : "Unable to load private image. Verify storage permissions."
        );
      }
    } finally {
      setLoading(false);
    }
  };

  const handleImageElementError = async () => {
    if (imageSrc?.startsWith("blob:")) {
      setImageSrc(null);
      setErrorMsg("Downloaded image file could not be decoded by the browser.");
      return;
    }
    setLoading(true);
    try {
      const { data: blobData, error } = await getSupabaseClient()
        .storage.from(bucket)
        .download(storagePath);
      if (error || !blobData) {
        throw new Error(error?.message ?? "Failed to fetch private image content.");
      }
      setBlobSource(blobData);
    } catch (err) {
      setImageSrc(null);
      setErrorMsg(
        err instanceof Error ? err.message : "Failed to load signed media image."
      );
    } finally {
      setLoading(false);
    }
  };

  if (imageSrc) {
    return (
      <div className="space-y-2">
        <img
          src={imageSrc}
          alt={alt}
          className={className}
          onError={() => void handleImageElementError()}
        />
        <div className="flex items-center justify-between text-[11px] text-slate-500">
          <span>Loaded from private bucket ({bucket})</span>
          <Button size="sm" variant="ghost" onClick={() => void loadImage()} disabled={loading}>
            Reload
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="mt-2 space-y-2">
      {errorMsg && (
        <Alert variant="error" title="Media Load Failed">
          {errorMsg}
        </Alert>
      )}
      <Button
        size="sm"
        variant="outline"
        disabled={loading}
        onClick={() => void loadImage()}
      >
        {loading ? "Loading Image..." : errorMsg ? "Retry Loading Image" : buttonLabel}
      </Button>
    </div>
  );
}
