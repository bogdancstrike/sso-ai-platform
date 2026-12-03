"""LiteLLM custom_auth hook: accept Keycloak access tokens as API credentials.

LiteLLM OSS calls this for every authenticated request
(general_settings.custom_auth: keycloak_auth.user_api_key_auth).

* Keycloak JWT (issuer == KEYCLOAK_ISSUER)  -> verified against the realm JWKS,
  audience and expiry checked, and the caller must hold a LiteLLM realm role.
  The returned identity is user_id = preferred_username, which is the same id
  the LiteLLM admin-UI SSO login uses. Spend therefore shows up per Keycloak user.
* Anything else (master key, sk-... virtual keys, admin-UI session tokens)
  -> the key string is returned unchanged, and LiteLLM's built-in key auth
  validates it as usual.
"""

from __future__ import annotations

import hashlib
import logging
import os

import jwt
from fastapi import HTTPException, Request

from litellm.proxy._types import LitellmUserRoles, UserAPIKeyAuth

log = logging.getLogger("keycloak_auth")

ISSUER = os.environ["KEYCLOAK_ISSUER"]
JWKS_URL = os.environ["KEYCLOAK_JWKS_URL"]
AUDIENCE = os.getenv("KEYCLOAK_AUDIENCE", "litellm")
ADMIN_ROLE = os.getenv("KEYCLOAK_ADMIN_ROLE", "litellm-admin")
USER_ROLE = os.getenv("KEYCLOAK_USER_ROLE", "litellm-user")

_jwks = jwt.PyJWKClient(JWKS_URL, cache_keys=True, lifespan=300, timeout=5)


def _keycloak_issuer(token: str) -> bool:
    if token.count(".") != 2:
        return False
    try:
        claims = jwt.decode(token, options={"verify_signature": False})
    except jwt.PyJWTError:
        return False
    return claims.get("iss") == ISSUER


def _roles(claims: dict) -> set[str]:
    roles = set(claims.get("roles") or [])
    roles |= set((claims.get("realm_access") or {}).get("roles") or [])
    return roles


# Placeholder key configured in opencode.json; the opencode plugin replaces it with a
# Keycloak token once the user has logged in. Seeing it here means "not logged in".
LOGIN_REQUIRED_KEY = "login-required"


async def user_api_key_auth(request: Request, api_key: str) -> UserAPIKeyAuth | str:
    if api_key == LOGIN_REQUIRED_KEY:
        raise HTTPException(
            status_code=401,
            detail="Not logged in. Type /login in opencode to sign in with Keycloak.",
        )
    if not api_key or not _keycloak_issuer(api_key):
        # Not a Keycloak token: let LiteLLM's built-in auth handle it.
        return api_key

    try:
        signing_key = _jwks.get_signing_key_from_jwt(api_key)
        claims = jwt.decode(
            api_key,
            signing_key.key,
            algorithms=["RS256", "ES256", "PS256"],
            audience=AUDIENCE,
            issuer=ISSUER,
            options={"require": ["exp", "iat", "sub"]},
        )
    except jwt.ExpiredSignatureError:
        raise HTTPException(status_code=401, detail="Keycloak token expired, log in again")
    except jwt.PyJWTError as e:
        log.info("rejected Keycloak token: %s", e)
        raise HTTPException(status_code=401, detail=f"Invalid Keycloak token: {e}")

    roles = _roles(claims)
    if ADMIN_ROLE in roles:
        role = LitellmUserRoles.PROXY_ADMIN
    elif USER_ROLE in roles:
        role = LitellmUserRoles.INTERNAL_USER
    else:
        raise HTTPException(status_code=403, detail=f"User lacks the '{USER_ROLE}' role in Keycloak")

    username = claims.get("preferred_username") or claims["sub"]
    client = claims.get("azp", "unknown")
    # Stable pseudo-key per (user, client) so spend logs group by client app too.
    pseudo_key = "kc-" + hashlib.sha256(f"{claims['sub']}:{client}".encode()).hexdigest()

    return UserAPIKeyAuth(
        api_key=pseudo_key,
        token=pseudo_key,
        key_alias=f"keycloak:{username}@{client}",
        user_id=username,
        user_email=claims.get("email"),
        user_role=role,
        metadata={"auth": "keycloak", "client": client, "sub": claims["sub"]},
    )
